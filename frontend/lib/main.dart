import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:math';
import 'package:fl_chart/fl_chart.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:intl/intl.dart';
import 'dart:html' as html; 

void main() => runApp(const NanoToxicApp());

class NanoToxicApp extends StatelessWidget {
  const NanoToxicApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'NanoToxic-ML',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00458B), brightness: Brightness.dark),
    ),
    home: const NanoPortal(),
  );
}

class NanoPortal extends StatefulWidget {
  const NanoPortal({super.key});
  @override
  State<NanoPortal> createState() => _NanoPortalState();
}

class _NanoPortalState extends State<NanoPortal> {
  // Real-Time Inputs
  String material = 'Gold';
  String medium = 'Water/Saline';
  double size = 50.0;
  double zeta = 0.0;
  double dosage = 50.0;

  // Analysis State
  String prediction = "--";
  double confidence = 0.0;
  String ghsCategory = "Waiting for Assessment...";
  bool isLoading = false;
  List<FlSpot> doseResponseData = [];

  // INTERACTIVE MATH: Calculates instantly as you move sliders
  double get effectiveSize => medium == 'Blood Plasma' ? size + 20 : size;
  double get liveSVRatio => 3 / (effectiveSize / 2); // S/V = 3/r (assuming size is diameter, r = size/2)
  
  void updateRegulatoryClass(String pred, double dose) {
    if (pred == "Non-Toxic") {
      ghsCategory = "Not Classified (Biocompatible)";
    } else {
      if (dose < 50) ghsCategory = "GHS Category 1: Fatal (Acute Toxicity)";
      else if (dose < 300) ghsCategory = "GHS Category 2: Danger (Toxic)";
      else ghsCategory = "GHS Category 3: Warning (Harmful)";
    }
  }

  Future<void> runFullClinicalAssessment() async {
    setState(() => isLoading = true);
    try {
      final response = await http.post(
        Uri.parse('https://nanotoxic-api-suhail.onrender.com/predict'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'core_material': material,
          'size_nm': effectiveSize,
          'zeta_potential_mv': zeta,
          'dosage_ug_ml': dosage,
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        setState(() {
          prediction = data['prediction'];
          confidence = double.parse(data['confidence'].replaceAll('%', ''));
          updateRegulatoryClass(prediction, dosage);
          
          // Generate realistic Dose-Response Curve
          doseResponseData = List.generate(11, (i) {
            double d = i * 50.0;
            // Sigmoidal curve based on dosage and particle stress
            double p = 1 / (1 + exp(-(0.02 * (d - (prediction == "Toxic" ? 100 : 300))))); 
            return FlSpot(d, p * 100);
          });
        });
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Error: Checking Backend Connection...")));
    } finally {
      setState(() => isLoading = false);
    }
  }

  // GUARANTEED WEB PDF EXPORT
  Future<void> exportResearchReport() async {
    final pdf = pw.Document();
    final now = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());

    pdf.addPage(pw.Page(
      build: (pw.Context context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text("KARUNYA UNIVERSITY - BIOTECHNOLOGY LAB", style: pw.TextStyle(fontSize: 14, color: PdfColors.blue800, fontWeight: pw.FontWeight.bold)),
          pw.Divider(),
          pw.Header(level: 1, text: "Nanotoxicology QSAR Clinical Report"),
          pw.Text("Generated on: $now"),
          pw.SizedBox(height: 20),
          pw.Text("PHYSICOCHEMICAL PARAMETERS", style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.Bullet(text: "Core Material: $material"),
          pw.Bullet(text: "Biological Medium: $medium"),
          pw.Bullet(text: "Synthesized Size: ${size.toStringAsFixed(1)} nm"),
          pw.Bullet(text: "Effective (Corona+) Size: ${effectiveSize.toStringAsFixed(1)} nm"),
          pw.Bullet(text: "Zeta Potential: ${zeta.toStringAsFixed(1)} mV"),
          pw.Bullet(text: "Test Dosage: ${dosage.toStringAsFixed(1)} µg/mL"),
          pw.SizedBox(height: 20),
          pw.Text("COMPUTATIONAL DESCRIPTORS", style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.Bullet(text: "S/V Ratio (Surface-to-Volume): ${liveSVRatio.toStringAsFixed(4)} nm⁻¹"),
          pw.SizedBox(height: 20),
          pw.Text("AI INFERENCE RESULTS", style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.Bullet(text: "Cytotoxicity Prediction: $prediction"),
          pw.Bullet(text: "Model Confidence: ${confidence.toStringAsFixed(1)}%"),
          pw.Bullet(text: "Regulatory Mapping: $ghsCategory"),
          pw.SizedBox(height: 40),
          pw.Text("CLINICAL DISCLAIMER: This report is generated via the NanoToxic-ML engine. Results should be cross-validated with in-vitro assays.", style: pw.TextStyle(fontStyle: pw.FontStyle.italic, fontSize: 10, color: PdfColors.grey)),
        ],
      ),
    ));

    // Web-Native Download Trick
    final bytes = await pdf.save();
    final blob = html.Blob([bytes], 'application/pdf');
    final url = html.Url.createObjectUrlFromBlob(blob);
    final anchor = html.AnchorElement(href: url)
      ..setAttribute("download", "Karunya_NanoToxic_${material}_Report.pdf")
      ..click();
    html.Url.revokeObjectUrl(url);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("NANOTOXIC-ML v7.0 | INTERACTIVE SYSTEM")),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            _buildBranding(),
            const SizedBox(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 2, child: _buildInteractivePanel()),
                const SizedBox(width: 20),
                Expanded(flex: 3, child: _buildDashboard()),
              ],
            )
          ],
        ),
      ),
    );
  }

  Widget _buildBranding() {
    return Card(
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Image.network(
              "https://admissions.karunya.edu/campaign/admissions/img/xku-logo.png.pagespeed.ic.zXkAwwgLWH.png",
              height: 70,
              errorBuilder: (c, e, s) => const Icon(Icons.science, size: 50, color: Colors.tealAccent),
            ),
            const SizedBox(width: 20),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Text("KARUNYA INSTITUTE OF TECHNOLOGY & SCIENCES", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Colors.tealAccent)),
                Text("Department of Biotechnology | High-Throughput QSAR Lab", style: TextStyle(fontSize: 12, color: Colors.grey)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInteractivePanel() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text("LIVE PARAMETERS", style: TextStyle(fontWeight: FontWeight.bold, color: Colors.tealAccent)),
            const Divider(),
            DropdownButtonFormField<String>(
              value: material,
              decoration: const InputDecoration(labelText: "Nanoparticle Core"),
              items: ['Gold', 'Silver', 'ZincOxide', 'Silica', 'IronOxide'].map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
              onChanged: (v) => setState(() => material = v!),
            ),
            DropdownButtonFormField<String>(
              value: medium,
              decoration: const InputDecoration(labelText: "Biological Medium"),
              items: ['Water/Saline', 'Blood Plasma', 'Lung Fluid'].map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
              onChanged: (v) => setState(() => medium = v!),
            ),
            const SizedBox(height: 10),
            _slider("Synthesized Size (nm)", size, 1, 200, (v) => setState(() => size = v)),
            _slider("Zeta Potential (mV)", zeta, -100, 100, (v) => setState(() => zeta = v)),
            _slider("Dosage (µg/mL)", dosage, 1, 500, (v) => setState(() => dosage = v)),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.teal, minimumSize: const Size(double.infinity, 50)),
              onPressed: isLoading ? null : runFullClinicalAssessment,
              icon: isLoading ? const CircularProgressIndicator(color: Colors.white) : const Icon(Icons.biotech),
              label: Text(isLoading ? "ANALYZING..." : "RUN AI ASSESSMENT", style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDashboard() {
    return Column(
      children: [
        // Real-Time Math Card (Updates as sliders move)
        Card(
          color: Colors.blueGrey.withOpacity(0.2),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _miniStat("Corona+ Size", "${effectiveSize.round()} nm", medium == 'Blood Plasma' ? Colors.orangeAccent : Colors.white),
                _miniStat("Live S/V Ratio", liveSVRatio.toStringAsFixed(4), Colors.white),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        // AI Inference Results
        Row(
          children: [
            Expanded(child: _statBox("PREDICTION", prediction, prediction == "Toxic" ? Colors.redAccent : Colors.greenAccent)),
            const SizedBox(width: 10),
            Expanded(flex: 2, child: _statBox("GHS CLASSIFICATION", ghsCategory, Colors.orange)),
          ],
        ),
        const SizedBox(height: 10),
        // Dose Response Graph
        if (doseResponseData.isNotEmpty) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  const Text("Clinical Dose-Response Simulation", style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 20),
                  SizedBox(
                    height: 180,
                    child: LineChart(
                      LineChartData(
                        gridData: FlGridData(show: true, drawVerticalLine: false),
                        titlesData: FlTitlesData(
                          leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 40)),
                          bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true)),
                          topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                        ),
                        borderData: FlBorderData(show: true, border: Border.all(color: Colors.white24)),
                        lineBarsData: [
                          LineChartBarData(
                            spots: doseResponseData,
                            isCurved: true,
                            color: prediction == "Toxic" ? Colors.redAccent : Colors.tealAccent,
                            barWidth: 4,
                            dotData: FlDotData(show: false),
                            belowBarData: BarAreaData(show: true, color: (prediction == "Toxic" ? Colors.redAccent : Colors.tealAccent).withOpacity(0.2)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          // PDF Download Button
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00458B), minimumSize: const Size(double.infinity, 55)),
            onPressed: exportResearchReport,
            icon: const Icon(Icons.download),
            label: const Text("DOWNLOAD RESEARCH DOSSIER (PDF)", style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ]
      ],
    );
  }

  Widget _statBox(String t, String v, Color c) => Container(
    padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 10),
    decoration: BoxDecoration(color: c.withOpacity(0.1), border: Border.all(color: c), borderRadius: BorderRadius.circular(12)),
    child: Column(children: [Text(t, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)), const SizedBox(height: 5), Text(v, textAlign: TextAlign.center, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: c))]),
  );

  Widget _miniStat(String l, String v, Color c) => Column(children: [Text(l, style: const TextStyle(fontSize: 12, color: Colors.grey)), Text(v, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: c))]);

  Widget _slider(String l, double v, double min, double max, Function(double) fn) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Padding(padding: const EdgeInsets.only(top: 15, left: 15), child: Text("$l: ${v.round()}", style: const TextStyle(fontWeight: FontWeight.bold))),
    Slider(value: v, min: min, max: max, activeColor: Colors.tealAccent, onChanged: fn),
  ]);
}