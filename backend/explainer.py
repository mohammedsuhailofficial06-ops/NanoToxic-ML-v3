import os
import joblib
import shap
import numpy as np
import pandas as pd
from descriptors import FEATURE_COLUMNS

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
MODEL_DIR = os.path.join(BASE_DIR, "models")

HUMAN_FEATURE_NAMES = {
    "core_size_nm": "Core Diameter (nm)",
    "hydrodynamic_size_nm": "Corona+ Hydrodynamic Size (nm)",
    "sv_ratio": "Surface-to-Volume Ratio (nm^-1)",
    "zeta_pristine_mv": "Pristine Zeta Potential (mV)",
    "zeta_bio_mv": "Biological Zeta Potential (mV)",
    "dosage_ug_ml": "Exposure Dosage (ug/mL)",
    "log_dosage": "Log10 Exposure Dose",
    "bandgap_eg_ev": "Electronic Bandgap Eg (eV)",
    "conduction_band_ec_ev": "Conduction Band Energy Ec (eV)",
    "redox_overlap_score": "Cellular Redox Overlap (ROS Trigger)",
    "electronegativity": "Pauling Electronegativity",
    "dissolution_kdiss": "Ion Dissolution Rate (kdiss)",
    "opsonin_index": "Protein Corona Opsonin Affinity",
    "cell_sensitivity": "Target Cell-Line Sensitivity",
    "phagocytic_index": "Macrophage Phagocytic Uptake Index",
}

class ExplainabilityAndRASAREngine:
    def __init__(self, cytotox_model):
        self.explainer = shap.TreeExplainer(cytotox_model)
        self.scaler = joblib.load(os.path.join(MODEL_DIR, "ad_scaler.joblib"))
        self.ref_df = pd.read_csv(os.path.join(MODEL_DIR, "qrasar_reference.csv"))
        self.ref_scaled = self.scaler.transform(self.ref_df[FEATURE_COLUMNS])

    def explain_shap(self, X_df: pd.DataFrame, top_k: int = 6) -> list:
        shap_vals = self.explainer.shap_values(X_df)
        # Handle both binary list output [class0, class1] and 2D/3D ndarray outputs across SHAP versions
        if isinstance(shap_vals, list):
            vals = np.array(shap_vals[1])[0]
        else:
            arr = np.array(shap_vals)
            vals = arr[0, :, 1] if arr.ndim == 3 else arr[0]

        contributions = []
        for idx, col in enumerate(FEATURE_COLUMNS):
            sv = float(vals[idx])
            contributions.append({
                "feature": col,
                "label": HUMAN_FEATURE_NAMES.get(col, col),
                "value": round(float(X_df[col].iloc[0]), 4),
                "shap_value": round(sv, 4),
                "direction": "Increases Toxicity Risk" if sv > 0 else "Protective / Mitigating",
            })

        contributions.sort(key=lambda x: abs(x["shap_value"]), reverse=True)
        return contributions[:top_k]

    def find_qrasar_neighbors(self, X_df: pd.DataFrame, k: int = 3) -> list:
        q_scaled = self.scaler.transform(X_df[FEATURE_COLUMNS])[0]
        dists = np.linalg.norm(self.ref_scaled - q_scaled, axis=1)
        nearest_idx = np.argsort(dists)[:k]

        neighbors = []
        for idx in nearest_idx:
            row = self.ref_df.iloc[idx]
            dist = float(dists[idx])
            similarity = round(float(1.0 / (1.0 + dist)) * 100.0, 1)
            neighbors.append({
                "sample_id": str(row["sample_id"]),
                "core_material": str(row["core_material"]),
                "biological_medium": str(row["biological_medium"]),
                "cell_line": str(row["cell_line"]),
                "core_size_nm": float(row["core_size_nm"]),
                "zeta_pristine_mv": float(row["zeta_pristine_mv"]),
                "dosage_ug_ml": float(row["dosage_ug_ml"]),
                "observed_ic50_ug_ml": float(row["ic50_ug_ml"]),
                "observed_label": "Cytotoxic" if int(row["cytotoxic_label"]) == 1 else "Biocompatible",
                "similarity_pct": similarity,
            })
        return neighbors
