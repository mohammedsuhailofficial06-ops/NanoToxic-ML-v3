import os
import json
import joblib
import numpy as np
import pandas as pd

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
MODEL_DIR = os.path.join(BASE_DIR, "models")

class ApplicabilityDomainEngine:
    def __init__(self):
        self.scaler = joblib.load(os.path.join(MODEL_DIR, "ad_scaler.joblib"))
        self.xtx_inv = np.load(os.path.join(MODEL_DIR, "ad_xtx_inv.npy"))
        with open(os.path.join(MODEL_DIR, "model_metadata.json"), "r", encoding="utf-8") as f:
            meta = json.load(f)
        self.h_star = float(meta["h_star_threshold"])

    def evaluate(self, X_df: pd.DataFrame) -> dict:
        X_scaled = self.scaler.transform(X_df)
        x_vec = np.column_stack([np.ones(X_scaled.shape[0]), X_scaled])[0]
        leverage = float(x_vec.T @ self.xtx_inv @ x_vec)
        in_domain = leverage <= self.h_star
        ratio = round(leverage / max(self.h_star, 1e-8), 3)

        return {
            "leverage_hi": round(leverage, 5),
            "warning_threshold_h_star": self.h_star,
            "leverage_ratio": ratio,
            "in_domain": bool(in_domain),
            "status": "IN-DOMAIN (OECD Principle 3 Validated)" if in_domain else "OUT-OF-DOMAIN (Extrapolation Warning)",
        }
