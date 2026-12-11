import 'dart:convert';
import 'dart:math' as math;
import 'dart:html' as html;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:fl_chart/fl_chart.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:intl/intl.dart';

void main() => runApp(const NanoQSARXApp());

class NanoQSARXApp extends StatelessWidget {
  const NanoQSARXApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NanoQSAR-X v8.0 | Computational Nanotoxicology Workbench',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0A0F18),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00E5A8),
          brightness: Brightness.dark,
          surface: const Color(0xFF111827),
        ),
        cardTheme: CardThemeData(
          color: const Color(0xFF111827),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Color(0xFF1F2937), width: 1),
          ),
        ),
      ),
      home: const WorkbenchHome(),
    );
  }
}

class WorkbenchHome extends StatefulWidget {
  const WorkbenchHome({super.key});

  @override
  State<WorkbenchHome> createState() => _WorkbenchHomeState();
}

class _WorkbenchHomeState extends State<WorkbenchHome> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _useLocalBackend = true;

  String get _baseUrl =>
      _useLocalBackend ? 'http://127.0.0.1:8000' : 'https://nanotoxic-api-suhail.onrender.com';

  // Single-particle query parameters
  final List<String> _cores = ['ZnO', 'Ag', 'CuO', 'TiO2', 'Fe3O4', 'Au', 'SiO2', 'CeO2', 'Al2O3', 'MWCNT'];
  final List<String> _media = [
    'Blood Plasma',
    'Cell Culture Media (DMEM+FBS)',
    'Lung Surfactant',
    'Water/Saline',
  ];
  final List<String> _cellLines = ['A549', 'HepG2', 'THP-1', 'Caco-2'];

  String _selectedCore = 'ZnO';
  String _selectedMedium = 'Blood Plasma';
  String _selectedCellLine = 'A549';
  double _sizeNm = 20.0;
  double _zetaMv = 25.0;
  double _dosageUgMl = 80.0;

  bool _isLoading = false;
  String? _errorMessage;
  Map<String, dynamic>? _predictionData;
  Map<String, dynamic>? _metadata;

  // Batch screening state
  final TextEditingController _apiKeyController = TextEditingController(text: 'ACADEMIC-FREE-TIER');
  late TextEditingController _csvController;
  bool _isBatchLoading = false;
  Map<String, dynamic>? _batchResult;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    final host = html.window.location.hostname ?? '';
    _useLocalBackend = host == 'localhost' || host == '127.0.0.1';

    _csvController = TextEditingController(
      text: 'core_material,biological_medium,cell_line,size_nm,zeta_mv,dosage_ug_ml\n'
          'ZnO,Blood Plasma,A549,20,25,80\n'
          'Au,Blood Plasma,HepG2,45,-22,25\n'
          'Ag,Lung Surfactant,THP-1,15,18,50\n'
          'SiO2,Cell Culture Media (DMEM+FBS),Caco-2,80,-30,40\n'
          'CuO,Blood Plasma,A549,18,20,60\n'
          'CeO2,Water/Saline,HepG2,35,-15,30',
    );
    _fetchMetadata();
    _runAssessment();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _apiKeyController.dispose();
    _csvController.dispose();
    super.dispose();
  }

  Future<void> _fetchMetadata() async {
    try {
      final resp = await http.get(Uri.parse('$_baseUrl/metadata')).timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        setState(() => _metadata = jsonDecode(resp.body));
      }
    } catch (_) {}
  }

  Future<void> _runAssessment() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final response = await http
          .post(
            Uri.parse('$_baseUrl/predict'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'core_material': _selectedCore,
              'biological_medium': _selectedMedium,
              'cell_line': _selectedCellLine,
              'size_nm': _sizeNm,
              'zeta_mv': _zetaMv,
              'dosage_ug_ml': _dosageUgMl,
            }),
          )
          .timeout(const Duration(seconds: 65));

      if (response.statusCode == 200) {
        setState(() {
          _predictionData = jsonDecode(response.body);
          _isLoading = false;
        });
      } else {
        setState(() {
          _errorMessage = 'API Error ${response.statusCode}: ${response.body}';
          _isLoading = false;
        });
      }
    } catch (e) {
      setState(() {
        _errorMessage = 'Connection failed ($_baseUrl): $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _runBatchScreening() async {
    setState(() {
      _isBatchLoading = true;
      _errorMessage = null;
    });

    try {
      final lines = _csvController.text.trim().split('\n');
      if (lines.length < 2) {
        throw Exception('Provide a header row and at least one sample row.');
      }
      final samples = [];
      for (int i = 1; i < lines.length; i++) {
        final cols = lines[i].split(',').map((e) => e.trim()).toList();
        if (cols.length < 6) continue;
        samples.add({
          'core_material': cols[0],
          'biological_medium': cols[1],
          'cell_line': cols[2],
          'size_nm': double.parse(cols[3]),
          'zeta_mv': double.parse(cols[4]),
          'dosage_ug_ml': double.parse(cols[5]),
        });
      }

      final resp = await http
          .post(
            Uri.parse('$_baseUrl/predict/batch'),
            headers: {
              'Content-Type': 'application/json',
              'X-API-Key': _apiKeyController.text.trim(),
            },
            body: jsonEncode({'samples': samples}),
          )
          .timeout(const Duration(seconds: 65));

      if (resp.statusCode == 200) {
        setState(() {
          _batchResult = jsonDecode(resp.body);
          _isBatchLoading = false;
        });
      } else {
        setState(() {
          _errorMessage = 'Batch Error ${resp.statusCode}: ${resp.body}';
          _isBatchLoading = false;
        });
      }
    } catch (e) {
      setState(() {
        _errorMessage = 'Batch Screening failed: $e';
        _isBatchLoading = false;
      });
    }
  }

  Future<void> _exportQmrfPdf() async {
    if (_predictionData == null) return;
    final pdf = pw.Document();
    final nowStr = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());
    final endpoints = _predictionData!['endpoints'] as Map<String, dynamic>;
    final desc = _predictionData!['descriptors'] as Map<String, dynamic>;
    final ad = _predictionData!['applicability_domain'] as Map<String, dynamic>;
    final shaps = _predictionData!['shap_explanations'] as List<dynamic>;
    final sbd = _predictionData!['safe_by_design'] as Map<String, dynamic>;

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Header(
            level: 0,
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('NanoQSAR-X v8.0 | OECD QMRF Dossier',
                    style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
                pw.Text(nowStr, style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
              ],
            ),
          ),
          pw.Text('Karunya Institute of Technology & Sciences — Computational Nanotoxicology Workbench',
              style: const pw.TextStyle(fontSize: 10, color: PdfColors.teal800)),
          pw.SizedBox(height: 12),
          pw.Text('1. Formulation & Biophysical Interface Descriptors',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            headers: ['Parameter', 'Value', 'Mechanistic Descriptor', 'Computed Value'],
            data: [
              ['Core Material', _selectedCore, 'Bandgap Eg / Conduction Ec', '${desc['bandgap_eg_ev']} eV / ${desc['conduction_band_ec_ev']} eV'],
              ['Biological Medium', _selectedMedium, 'Corona+ Diameter / S:V', '${desc['hydrodynamic_size_nm']} nm / ${desc['sv_ratio']} nm^-1'],
              ['Target Cell Line', _selectedCellLine, 'Bio Zeta Potential (zeta_bio)', '${desc['zeta_bio_mv']} mV'],
              ['Exposure Dose', '${_dosageUgMl.toStringAsFixed(1)} ug/mL', 'Redox Overlap / Dissolution kdiss', '${desc['redox_overlap_score']} / ${desc['dissolution_kdiss']}'],
            ],
          ),
          pw.SizedBox(height: 14),
          pw.Text('2. Multi-Endpoint Toxicity & OECD Applicability Domain (Principle 3)',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          pw.Bullet(text: 'Overall Verdict: ${_predictionData!['prediction']} (Confidence: ${_predictionData!['confidence']})'),
          pw.Bullet(text: 'Predicted Quantitative IC50: ${endpoints['predicted_ic50_ug_ml']} ug/mL (log10 IC50 = ${endpoints['predicted_log_ic50']})'),
          pw.Bullet(text: 'ROS Oxidative Stress Probability: ${endpoints['ros_oxidative_stress_pct']}% (${endpoints['ros_status']})'),
          pw.Bullet(text: 'GHS Classification: ${endpoints['ghs_classification']}'),
          pw.Bullet(text: 'Applicability Domain Leverage (hi / h*): ${ad['leverage_hi']} / ${ad['warning_threshold_h_star']} -> ${ad['status']}'),
          pw.SizedBox(height: 14),
          pw.Text('3. SHAP Feature Attribution Drivers (OECD Principle 5)',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            headers: ['Mechanistic Feature', 'Input Value', 'SHAP Impact', 'Direction'],
            data: shaps
                .map((s) => [s['label'], '${s['value']}', '${s['shap_value']}', s['direction']])
                .toList(),
          ),
          pw.SizedBox(height: 14),
          pw.Text('4. Inverse Safe-by-Design (SbD) Counterfactual Recommendations',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          pw.Text(sbd['message'] ?? ''),
          if ((sbd['recommendations'] as List).isNotEmpty)
            ...(sbd['recommendations'] as List).map((rec) => pw.Bullet(
                text: 'Target ${rec['target_core']} (${rec['target_size_nm']} nm, ${rec['target_zeta_mv']} mV, ${rec['target_dosage_ug_ml']} ug/mL) '
                    '-> Risk drops to ${rec['new_risk_pct']}% (IC50: ${rec['predicted_ic50_ug_ml']} ug/mL): ${(rec['modifications'] as List).join("; ")}')),
        ],
      ),
    );

    final bytes = await pdf.save();
    final blob = html.Blob([bytes], 'application/pdf');
    final url = html.Url.createObjectUrlFromBlob(blob);
    html.AnchorElement(href: url)
      ..setAttribute('download', 'NanoQSAR-X_QMRF_${_selectedCore}_${_selectedCellLine}.pdf')
      ..click();
    html.Url.revokeObjectUrl(url);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0D1422),
        elevation: 0,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: const Color(0xFF00E5A8).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.biotech, color: Color(0xFF00E5A8), size: 22),
            ),
            const SizedBox(width: 12),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'NanoQSAR-X v8.0',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, letterSpacing: 0.5),
                ),
                Text(
                  'Explainable Multi-Endpoint QNTR & Inverse Safe-by-Design Workbench',
                  style: TextStyle(fontSize: 11, color: Color(0xFF9CA3AF)),
                ),
              ],
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: ActionChip(
              avatar: Icon(
                _useLocalBackend ? Icons.computer : Icons.cloud_done,
                size: 16,
                color: const Color(0xFF00E5A8),
              ),
              label: Text(
                _useLocalBackend ? 'Local Engine (8000)' : 'Cloud Engine (Render)',
                style: const TextStyle(fontSize: 12),
              ),
              onPressed: () {
                setState(() => _useLocalBackend = !_useLocalBackend);
                _fetchMetadata();
                _runAssessment();
              },
            ),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: const Color(0xFF00E5A8),
          labelColor: const Color(0xFF00E5A8),
          unselectedLabelColor: const Color(0xFF9CA3AF),
          tabs: const [
            Tab(icon: Icon(Icons.science_outlined), text: 'Single-Particle Workbench'),
            Tab(icon: Icon(Icons.table_chart_outlined), text: 'Batch CSV Screening'),
            Tab(icon: Icon(Icons.verified_outlined), text: 'OECD Validation & Benchmarks'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildSingleParticleTab(),
          _buildBatchTab(),
          _buildValidationTab(),
        ],
      ),
    );
  }

  Widget _buildSingleParticleTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth > 980;
          if (isWide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 350, child: _buildControlPanel()),
                const SizedBox(width: 18),
                Expanded(child: _buildResultsPanel()),
              ],
            );
          }
          return Column(
            children: [
              _buildControlPanel(),
              const SizedBox(height: 18),
              _buildResultsPanel(),
            ],
          );
        },
      ),
    );
  }

  Widget _buildControlPanel() {
    final desc = _predictionData?['descriptors'] as Map<String, dynamic>?;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'NANO-BIO FORMULATION INPUTS',
              style: TextStyle(color: Color(0xFF00E5A8), fontWeight: FontWeight.bold, fontSize: 12, letterSpacing: 1.0),
            ),
            const Divider(height: 22, color: Color(0xFF1F2937)),
            _buildDropdown('Nanoparticle Core Formula', _selectedCore, _cores, (v) => setState(() => _selectedCore = v!)),
            const SizedBox(height: 12),
            _buildDropdown('Biological Dispersion Medium', _selectedMedium, _media, (v) => setState(() => _selectedMedium = v!)),
            const SizedBox(height: 12),
            _buildDropdown('Target Human Cell Line', _selectedCellLine, _cellLines, (v) => setState(() => _selectedCellLine = v!)),
            const SizedBox(height: 16),
            _buildSlider('Synthesized Diameter (nm)', _sizeNm, 5, 150, '${_sizeNm.toStringAsFixed(0)} nm',
                (v) => setState(() => _sizeNm = v)),
            _buildSlider('Pristine Zeta Potential (mV)', _zetaMv, -45, 45, '${_zetaMv >= 0 ? "+" : ""}${_zetaMv.toStringAsFixed(0)} mV',
                (v) => setState(() => _zetaMv = v)),
            _buildSlider('Exposure Dosage (ug/mL)', _dosageUgMl, 1, 300, '${_dosageUgMl.toStringAsFixed(1)} ug/mL',
                (v) => setState(() => _dosageUgMl = v)),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF00B884),
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: _isLoading ? null : _runAssessment,
                icon: _isLoading
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                    : const Icon(Icons.analytics_outlined),
                label: Text(_isLoading ? 'COMPUTING QNTR...' : 'RUN MULTI-ENDPOINT QSAR',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 40,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF00E5A8),
                  side: const BorderSide(color: Color(0xFF00E5A8)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: _predictionData == null ? null : _exportQmrfPdf,
                icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                label: const Text('Export OECD QMRF Dossier (PDF)', style: TextStyle(fontSize: 12)),
              ),
            ),
            if (desc != null) ...[
              const Divider(height: 26, color: Color(0xFF1F2937)),
              const Text(
                'COMPUTED QUANTUM & CORONA DESCRIPTORS',
                style: TextStyle(color: Color(0xFF9CA3AF), fontWeight: FontWeight.bold, fontSize: 11),
              ),
              const SizedBox(height: 8),
              _kvRow('Corona+ Hydrodynamic Size', '${desc['hydrodynamic_size_nm']} nm'),
              _kvRow('Surface-to-Volume (S/V)', '${desc['sv_ratio']} nm^-1'),
              _kvRow('Biological Zeta (zeta_bio)', '${desc['zeta_bio_mv']} mV'),
              _kvRow('Conduction Band (Ec)', '${desc['conduction_band_ec_ev']} eV'),
              _kvRow('Cellular Redox Overlap', '${desc['redox_overlap_score']}'),
              _kvRow('Dissolution Constant (kdiss)', '${desc['dissolution_kdiss']}'),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildResultsPanel() {
    if (_errorMessage != null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(_errorMessage!, style: const TextStyle(color: Colors.redAccent)),
        ),
      );
    }
    if (_predictionData == null) {
      return const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()));
    }

    final isToxic = _predictionData!['prediction'] == 'Toxic';
    final endpoints = _predictionData!['endpoints'] as Map<String, dynamic>;
    final ad = _predictionData!['applicability_domain'] as Map<String, dynamic>;
    final shaps = _predictionData!['shap_explanations'] as List<dynamic>;
    final neighbors = _predictionData!['qrasar_neighbors'] as List<dynamic>;
    final sbd = _predictionData!['safe_by_design'] as Map<String, dynamic>;
    final ic50 = (endpoints['predicted_ic50_ug_ml'] as num).toDouble();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Multi-Endpoint Summary Strip
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _metricCard(
              'CYTOTOXICITY VERDICT',
              '${_predictionData!['prediction']} (${_predictionData!['confidence']})',
              endpoints['ghs_classification'],
              isToxic ? const Color(0xFFEF4444) : const Color(0xFF10B981),
            ),
            _metricCard(
              'PREDICTED IC50 (POTENCY)',
              '${ic50.toStringAsFixed(2)} ug/mL',
              'log10(IC50) = ${endpoints['predicted_log_ic50']}',
              const Color(0xFF38BDF8),
            ),
            _metricCard(
              'ROS OXIDATIVE STRESS',
              '${endpoints['ros_oxidative_stress_pct']}%',
              endpoints['ros_status'],
              (endpoints['ros_oxidative_stress_pct'] as num) >= 50 ? const Color(0xFFF59E0B) : const Color(0xFF10B981),
            ),
            _metricCard(
              'OECD PRINCIPLE 3 (AD)',
              ad['in_domain'] == true ? 'IN-DOMAIN' : 'OUT-OF-DOMAIN',
              'Leverage hi=${ad['leverage_hi']} (h*=${ad['warning_threshold_h_star']})',
              ad['in_domain'] == true ? const Color(0xFF00E5A8) : const Color(0xFFF97316),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // 2. Inverse Safe-by-Design Counterfactual Engine
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.auto_fix_high, color: Color(0xFF00E5A8), size: 20),
                    const SizedBox(width: 8),
                    const Text(
                      'INVERSE SAFE-BY-DESIGN (SbD) COUNTERFACTUAL OPTIMIZER',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF00E5A8)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(sbd['message'] ?? '', style: const TextStyle(color: Color(0xFFD1D5DB), fontSize: 13)),
                if ((sbd['recommendations'] as List).isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ...(sbd['recommendations'] as List).map((rec) {
                    final mods = (rec['modifications'] as List).cast<String>();
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0D1422),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.45)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${rec['outcome'].toString().toUpperCase()} PATHWAY -> Risk: ${rec['new_risk_pct']}% (-${rec['risk_reduction_pct']}%) | IC50: ${rec['predicted_ic50_ug_ml']} ug/mL',
                                  style: const TextStyle(
                                      color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 12),
                                ),
                                const SizedBox(height: 4),
                                ...mods.map((m) => Text('• $m', style: const TextStyle(fontSize: 12, color: Color(0xFFE5E7EB)))),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF10B981),
                              foregroundColor: Colors.black,
                            ),
                            onPressed: () {
                              setState(() {
                                _selectedCore = rec['target_core'];
                                _sizeNm = (rec['target_size_nm'] as num).toDouble().clamp(5.0, 150.0);
                                _zetaMv = (rec['target_zeta_mv'] as num).toDouble().clamp(-45.0, 45.0);
                                _dosageUgMl = (rec['target_dosage_ug_ml'] as num).toDouble().clamp(1.0, 300.0);
                              });
                              _runAssessment();
                            },
                            child: const Text('Apply Tweaks', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // 3. SHAP Waterfall Drivers + Sigmoidal Dose-Response Chart
        LayoutBuilder(
          builder: (context, c) {
            final sideBySide = c.maxWidth > 760;
            final shapWidget = _buildShapCard(shaps);
            final curveWidget = _buildDoseCurveCard(ic50);
            if (sideBySide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: shapWidget),
                  const SizedBox(width: 16),
                  Expanded(child: curveWidget),
                ],
              );
            }
            return Column(children: [shapWidget, const SizedBox(height: 16), curveWidget]);
          },
        ),
        const SizedBox(height: 16),

        // 4. q-RASAR Literature Read-Across Analogs
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'q-RASAR NEAREST-NEIGHBOR READ-ACROSS ANALOGS',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF38BDF8)),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    headingRowHeight: 36,
                    dataRowMinHeight: 38,
                    dataRowMaxHeight: 42,
                    columns: const [
                      DataColumn(label: Text('Ref ID')),
                      DataColumn(label: Text('Core')),
                      DataColumn(label: Text('Medium')),
                      DataColumn(label: Text('Cell Line')),
                      DataColumn(label: Text('Size / Zeta')),
                      DataColumn(label: Text('Observed IC50')),
                      DataColumn(label: Text('Verdict')),
                      DataColumn(label: Text('Similarity')),
                    ],
                    rows: neighbors.map((n) {
                      final obsToxic = n['observed_label'] == 'Cytotoxic';
                      return DataRow(cells: [
                        DataCell(Text(n['sample_id'])),
                        DataCell(Text(n['core_material'], style: const TextStyle(fontWeight: FontWeight.bold))),
                        DataCell(Text(n['biological_medium'])),
                        DataCell(Text(n['cell_line'])),
                        DataCell(Text('${n['core_size_nm']} nm / ${n['zeta_pristine_mv']} mV')),
                        DataCell(Text('${n['observed_ic50_ug_ml']} ug/mL')),
                        DataCell(Text(
                          n['observed_label'],
                          style: TextStyle(color: obsToxic ? Colors.redAccent : const Color(0xFF10B981), fontWeight: FontWeight.bold),
                        )),
                        DataCell(Text('${n['similarity_pct']}%')),
                      ]);
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildShapCard(List<dynamic> shaps) {
    double maxAbs = 0.01;
    for (final s in shaps) {
      final v = (s['shap_value'] as num).abs().toDouble();
      if (v > maxAbs) maxAbs = v;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'SHAP FEATURE ATTRIBUTION (OECD PRINCIPLE 5)',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF00E5A8)),
            ),
            const SizedBox(height: 4),
            const Text('Red = Increases Toxicity Risk | Green = Protective Mitigation',
                style: TextStyle(fontSize: 11, color: Color(0xFF9CA3AF))),
            const SizedBox(height: 14),
            ...shaps.map((s) {
              final val = (s['shap_value'] as num).toDouble();
              final frac = (val.abs() / maxAbs).clamp(0.05, 1.0);
              final isRisk = val > 0;
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text('${s['label']} (${s['value']})',
                              style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis),
                        ),
                        Text(
                          '${val >= 0 ? "+" : ""}${val.toStringAsFixed(3)}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: isRisk ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                      value: frac,
                      minHeight: 7,
                      backgroundColor: const Color(0xFF1F2937),
                      color: isRisk ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildDoseCurveCard(double ic50) {
    final spots = <FlSpot>[];
    for (int i = 0; i <= 20; i++) {
      final dose = 1.0 + (i * 15.0);
      // Hill equation cell viability % anchored at predicted IC50
      final viability = 100.0 / (1.0 + math.pow(dose / math.max(ic50, 0.5), 1.65));
      spots.add(FlSpot(dose, viability.clamp(0.0, 100.0)));
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'SIGMOIDAL DOSE-RESPONSE VIABILITY CURVE',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF38BDF8)),
            ),
            const SizedBox(height: 4),
            Text('Hill-Slope Cellular Viability (%) vs. Dose (ug/mL) | IC50 = ${ic50.toStringAsFixed(1)} ug/mL',
                style: const TextStyle(fontSize: 11, color: Color(0xFF9CA3AF))),
            const SizedBox(height: 16),
            SizedBox(
              height: 215,
              child: LineChart(
                LineChartData(
                  minY: 0,
                  maxY: 100,
                  gridData: FlGridData(
                    show: true,
                    getDrawingHorizontalLine: (_) => const FlLine(color: Color(0xFF1F2937), strokeWidth: 1),
                    getDrawingVerticalLine: (_) => const FlLine(color: Color(0xFF1F2937), strokeWidth: 1),
                  ),
                  titlesData: FlTitlesData(
                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 34,
                        interval: 25,
                        getTitlesWidget: (v, _) => Text('${v.toInt()}%', style: const TextStyle(fontSize: 10, color: Color(0xFF9CA3AF))),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: 75,
                        getTitlesWidget: (v, _) => Text('${v.toInt()}', style: const TextStyle(fontSize: 10, color: Color(0xFF9CA3AF))),
                      ),
                    ),
                  ),
                  borderData: FlBorderData(show: true, border: Border.all(color: const Color(0xFF374151))),
                  lineBarsData: [
                    LineChartBarData(
                      spots: spots,
                      isCurved: true,
                      color: const Color(0xFF00E5A8),
                      barWidth: 3,
                      dotData: const FlDotData(show: false),
                      belowBarData: BarAreaData(
                        show: true,
                        color: const Color(0xFF00E5A8).withValues(alpha: 0.14),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBatchTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'HIGH-THROUGHPUT MULTI-FORMULATION SCREENING (CSV / API)',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF00E5A8)),
                      ),
                      SizedBox(
                        width: 240,
                        child: TextField(
                          controller: _apiKeyController,
                          style: const TextStyle(fontSize: 12),
                          decoration: const InputDecoration(
                            labelText: 'SaaS API Tier Key',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Enter CSV rows (core_material, biological_medium, cell_line, size_nm, zeta_mv, dosage_ug_ml):',
                    style: TextStyle(fontSize: 12, color: Color(0xFF9CA3AF)),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _csvController,
                    maxLines: 7,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                    decoration: const InputDecoration(border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF00B884),
                      foregroundColor: Colors.black,
                    ),
                    onPressed: _isBatchLoading ? null : _runBatchScreening,
                    icon: const Icon(Icons.playlist_play),
                    label: Text(_isBatchLoading ? 'SCREENING LIBRARY...' : 'RUN BATCH QSAR SCREENING',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ),
          ),
          if (_batchResult != null) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tier: ${_batchResult!['tier']} | Total Screened: ${_batchResult!['total_screened']} | '
                      'Toxic Flagged: ${_batchResult!['toxic_flagged']} | Biocompatible: ${_batchResult!['safe_flagged']}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF38BDF8)),
                    ),
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columns: const [
                          DataColumn(label: Text('#')),
                          DataColumn(label: Text('Core')),
                          DataColumn(label: Text('Cell Line')),
                          DataColumn(label: Text('Size / Zeta / Dose')),
                          DataColumn(label: Text('Verdict')),
                          DataColumn(label: Text('Risk %')),
                          DataColumn(label: Text('IC50 (ug/mL)')),
                          DataColumn(label: Text('ROS %')),
                          DataColumn(label: Text('In AD')),
                          DataColumn(label: Text('Primary SHAP Driver')),
                        ],
                        rows: (_batchResult!['results'] as List).map((r) {
                          final toxic = r['prediction'] == 'Toxic';
                          return DataRow(cells: [
                            DataCell(Text('${r['index']}')),
                            DataCell(Text(r['core_material'], style: const TextStyle(fontWeight: FontWeight.bold))),
                            DataCell(Text(r['cell_line'])),
                            DataCell(Text('${r['size_nm']}nm | ${r['zeta_mv']}mV | ${r['dosage_ug_ml']}ug')),
                            DataCell(Text(r['prediction'],
                                style: TextStyle(color: toxic ? Colors.redAccent : const Color(0xFF10B981), fontWeight: FontWeight.bold))),
                            DataCell(Text('${r['cytotoxicity_prob_pct']}%')),
                            DataCell(Text('${r['predicted_ic50_ug_ml']}')),
                            DataCell(Text('${r['ros_stress_pct']}%')),
                            DataCell(Text(r['in_applicability_domain'] == true ? 'YES' : 'WARN')),
                            DataCell(Text(r['top_driver'])),
                          ]);
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildValidationTab() {
    if (_metadata == null) {
      return const Center(child: Text('Connect to NanoQSAR-X backend to load OECD validation metrics.'));
    }
    final metrics = _metadata!['metrics'] as Map<String, dynamic>;
    final benchmarks = _metadata!['benchmarks'] as List<dynamic>;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _metricCard('CHAMPION ALGORITHM', _metadata!['champion_algorithm'], _metadata!['model_version'], const Color(0xFF00E5A8)),
              _metricCard('CYTOTOXICITY TEST ROC-AUC', '${metrics['cytotox_test_auc']}', 'External 20% Holdout Set', const Color(0xFF38BDF8)),
              _metricCard('IC50 REGRESSION R2 / RMSE', '${metrics['ic50_test_r2']}', 'RMSE = ${metrics['ic50_test_rmse']} log10(ug/mL)', const Color(0xFF10B981)),
              _metricCard('ROS ENDPOINT ROC-AUC', '${metrics['ros_test_auc']}', 'Warning Leverage h* = ${_metadata!['h_star_threshold']}', const Color(0xFFF59E0B)),
            ],
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'MULTI-ALGORITHM BENCHMARK & Y-RANDOMIZATION (OECD PRINCIPLE 4)',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF00E5A8)),
                  ),
                  const SizedBox(height: 10),
                  DataTable(
                    columns: const [
                      DataColumn(label: Text('Algorithm')),
                      DataColumn(label: Text('5-Fold CV ROC-AUC')),
                      DataColumn(label: Text('Test Accuracy')),
                      DataColumn(label: Text('Test ROC-AUC')),
                      DataColumn(label: Text('Test F1-Score')),
                      DataColumn(label: Text('Y-Randomization AUC')),
                    ],
                    rows: benchmarks.map((b) {
                      return DataRow(cells: [
                        DataCell(Text(b['Algorithm'], style: const TextStyle(fontWeight: FontWeight.bold))),
                        DataCell(Text('${b['CV5_ROC_AUC']}')),
                        DataCell(Text('${b['Test_Accuracy']}')),
                        DataCell(Text('${b['Test_ROC_AUC']}')),
                        DataCell(Text('${b['Test_F1']}')),
                        DataCell(Text('${b['Y_Rand_AUC']} (Chance Baseline)')),
                      ]);
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDropdown(String label, String value, List<String> items, ValueChanged<String?> onChanged) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF9CA3AF))),
        const SizedBox(height: 4),
        DropdownButtonFormField<String>(
          initialValue: value,
          isExpanded: true,
          decoration: const InputDecoration(
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            border: OutlineInputBorder(),
          ),
          items: items.map((e) => DropdownMenuItem(value: e, child: Text(e, style: const TextStyle(fontSize: 13)))).toList(),
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildSlider(String label, double val, double min, double max, String display, ValueChanged<double> onChanged) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFFD1D5DB))),
            Text(display, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF00E5A8))),
          ],
        ),
        Slider(
          value: val,
          min: min,
          max: max,
          activeColor: const Color(0xFF00E5A8),
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _kvRow(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: const TextStyle(fontSize: 11, color: Color(0xFF9CA3AF))),
          Text(v, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFE5E7EB))),
        ],
      ),
    );
  }

  Widget _metricCard(String title, String primary, String sub, Color accent) {
    return Container(
      width: 225,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF111827),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.55), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 10, color: Color(0xFF9CA3AF), letterSpacing: 0.7)),
          const SizedBox(height: 6),
          Text(primary, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: accent)),
          const SizedBox(height: 4),
          Text(sub, style: const TextStyle(fontSize: 11, color: Color(0xFFD1D5DB)), maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}
