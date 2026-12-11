import numpy as np
import pandas as pd

# Literature-grounded periodic, electronic, and dissolution descriptors for nanomaterials
# Ec: Conduction Band Energy (eV vs vacuum); Cellular redox window: -4.12 to -4.84 eV (Burello & Worth, 2011)
CORE_PROPERTIES = {
    "Au":    {"eg": 0.00, "ec": -5.10, "electroneg": 2.54, "kdiss": 0.02, "molar_mass": 196.97, "density": 19.30, "core_id": 0},
    "Ag":    {"eg": 0.00, "ec": -4.26, "electroneg": 1.93, "kdiss": 0.78, "molar_mass": 107.87, "density": 10.49, "core_id": 1},
    "ZnO":   {"eg": 3.37, "ec": -4.19, "electroneg": 1.65, "kdiss": 0.92, "molar_mass": 81.38,  "density": 5.61,  "core_id": 2},
    "TiO2":  {"eg": 3.20, "ec": -4.21, "electroneg": 1.54, "kdiss": 0.05, "molar_mass": 79.87,  "density": 4.23,  "core_id": 3},
    "CuO":   {"eg": 1.20, "ec": -4.07, "electroneg": 1.90, "kdiss": 0.88, "molar_mass": 79.55,  "density": 6.31,  "core_id": 4},
    "Fe3O4": {"eg": 0.10, "ec": -4.78, "electroneg": 1.83, "kdiss": 0.25, "molar_mass": 231.53, "density": 5.17,  "core_id": 5},
    "SiO2":  {"eg": 8.90, "ec": -0.90, "electroneg": 1.90, "kdiss": 0.12, "molar_mass": 60.08,  "density": 2.65,  "core_id": 6},
    "CeO2":  {"eg": 3.19, "ec": -3.50, "electroneg": 1.12, "kdiss": 0.04, "molar_mass": 172.11, "density": 7.22,  "core_id": 7},
    "Al2O3": {"eg": 8.80, "ec": -1.00, "electroneg": 1.61, "kdiss": 0.08, "molar_mass": 101.96, "density": 3.95,  "core_id": 8},
    "MWCNT": {"eg": 0.50, "ec": -4.60, "electroneg": 2.55, "kdiss": 0.01, "molar_mass": 12.01,  "density": 2.10,  "core_id": 9},
}

MEDIUM_PROPERTIES = {
    "Water/Saline": {"delta_nm": 0.0,  "zeta_damp": 1.00, "opsonin_idx": 0.05, "med_id": 0},
    "Cell Culture Media (DMEM+FBS)": {"delta_nm": 12.0, "zeta_damp": 0.55, "opsonin_idx": 0.45, "med_id": 1},
    "Blood Plasma": {"delta_nm": 22.0, "zeta_damp": 0.35, "opsonin_idx": 0.85, "med_id": 2},
    "Lung Surfactant": {"delta_nm": 15.0, "zeta_damp": 0.48, "opsonin_idx": 0.65, "med_id": 3},
}

CELL_LINE_PROPERTIES = {
    "A549":  {"tissue": "Lung Alveolar Epithelial", "sensitivity": 1.05, "phagocytic": 0.20, "cell_id": 0},
    "HepG2": {"tissue": "Hepatocellular (Liver)",   "sensitivity": 1.15, "phagocytic": 0.30, "cell_id": 1},
    "THP-1": {"tissue": "Macrophage / Immune",      "sensitivity": 1.35, "phagocytic": 0.95, "cell_id": 2},
    "Caco-2":{"tissue": "Intestinal Epithelial",    "sensitivity": 0.85, "phagocytic": 0.15, "cell_id": 3},
}

FEATURE_COLUMNS = [
    "core_size_nm",
    "hydrodynamic_size_nm",
    "sv_ratio",
    "zeta_pristine_mv",
    "zeta_bio_mv",
    "dosage_ug_ml",
    "log_dosage",
    "bandgap_eg_ev",
    "conduction_band_ec_ev",
    "redox_overlap_score",
    "electronegativity",
    "dissolution_kdiss",
    "opsonin_index",
    "cell_sensitivity",
    "phagocytic_index",
]

def compute_descriptors(core: str, medium: str, cell_line: str, size_nm: float, zeta_mv: float, dosage_ug_ml: float) -> dict:
    c = CORE_PROPERTIES.get(core, CORE_PROPERTIES["Au"])
    m = MEDIUM_PROPERTIES.get(medium, MEDIUM_PROPERTIES["Water/Saline"])
    cl = CELL_LINE_PROPERTIES.get(cell_line, CELL_LINE_PROPERTIES["A549"])

    hydro_size = max(1.0, float(size_nm) + m["delta_nm"])
    radius_nm = hydro_size / 2.0
    sv_ratio = round(3.0 / radius_nm, 4)

    # Protein corona dampens extreme surface charge toward slightly negative (-10 to -15 mV)
    zeta_bio = round((float(zeta_mv) * m["zeta_damp"]) - (4.0 * m["opsonin_idx"]), 2)
    log_dosage = round(float(np.log10(max(0.1, float(dosage_ug_ml)))), 4)

    # Gaussian overlap of Conduction Band Ec with cellular redox window (-4.12 to -4.84 eV, center -4.48 eV)
    redox_center = -4.48
    redox_overlap = round(float(np.exp(-((c["ec"] - redox_center) ** 2) / (2 * (0.36 ** 2)))), 4)

    return {
        "core_size_nm": float(size_nm),
        "hydrodynamic_size_nm": round(hydro_size, 2),
        "sv_ratio": sv_ratio,
        "zeta_pristine_mv": float(zeta_mv),
        "zeta_bio_mv": zeta_bio,
        "dosage_ug_ml": float(dosage_ug_ml),
        "log_dosage": log_dosage,
        "bandgap_eg_ev": c["eg"],
        "conduction_band_ec_ev": c["ec"],
        "redox_overlap_score": redox_overlap,
        "electronegativity": c["electroneg"],
        "dissolution_kdiss": c["kdiss"],
        "opsonin_index": m["opsonin_idx"],
        "cell_sensitivity": cl["sensitivity"],
        "phagocytic_index": cl["phagocytic"],
    }

def build_feature_vector(core: str, medium: str, cell_line: str, size_nm: float, zeta_mv: float, dosage_ug_ml: float) -> pd.DataFrame:
    desc = compute_descriptors(core, medium, cell_line, size_nm, zeta_mv, dosage_ug_ml)
    return pd.DataFrame([[desc[col] for col in FEATURE_COLUMNS]], columns=FEATURE_COLUMNS)
