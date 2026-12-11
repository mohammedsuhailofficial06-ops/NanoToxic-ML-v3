import numpy as np
from descriptors import build_feature_vector

PASSIVATION_CORES = {
    "ZnO": ("SiO2", "Silica (SiO2) core-shell passivation to suppress Zn2+ ion dissolution"),
    "CuO": ("TiO2", "Titania (TiO2) shell encapsulation to block Cu2+ leaching"),
    "Ag":  ("Au",   "Gold (Au) shell alloying/passivation to curb Ag+ ion release"),
}

class SafeByDesignOptimizer:
    def __init__(self, cytotox_model, ros_model, ic50_model):
        self.cytotox_model = cytotox_model
        self.ros_model = ros_model
        self.ic50_model = ic50_model

    def optimize(self, core: str, medium: str, cell_line: str, size_nm: float, zeta_mv: float, dosage_ug_ml: float) -> dict:
        X_orig = build_feature_vector(core, medium, cell_line, size_nm, zeta_mv, dosage_ug_ml)
        orig_prob = float(self.cytotox_model.predict_proba(X_orig)[0, 1])

        if orig_prob < 0.45:
            return {
                "optimization_needed": False,
                "original_risk_pct": round(orig_prob * 100.0, 2),
                "message": "Current formulation already meets Safe-by-Design biocompatibility criteria (<45% cytotoxicity probability).",
                "recommendations": [],
            }

        candidate_cores = [core]
        if core in PASSIVATION_CORES:
            candidate_cores.append(PASSIVATION_CORES[core][0])

        candidate_sizes = sorted(list(set([size_nm, max(size_nm, 45.0), max(size_nm, 85.0), 120.0])))
        candidate_zetas = sorted(list(set([zeta_mv, -18.0, -32.0])))
        candidate_doses = sorted(list(set([
            dosage_ug_ml,
            round(dosage_ug_ml * 0.25, 1),
            10.0,
            5.0,
            2.0,
        ])))

        candidates = []
        for c in candidate_cores:
            for s in candidate_sizes:
                for z in candidate_zetas:
                    for d in candidate_doses:
                        if c == core and s == size_nm and z == zeta_mv and d == dosage_ug_ml:
                            continue
                        X_cand = build_feature_vector(c, medium, cell_line, s, z, d)
                        prob = float(self.cytotox_model.predict_proba(X_cand)[0, 1])
                        if prob < orig_prob - 0.15:
                            core_penalty = 0.65 if c != core else 0.0
                            penalty = (
                                core_penalty
                                + abs(s - size_nm) / 100.0
                                + abs(z - zeta_mv) / 60.0
                                + abs(np.log10(max(d, 0.1)) - np.log10(max(dosage_ug_ml, 0.1)))
                            )
                            pred_ic50 = round(float(10 ** self.ic50_model.predict(X_cand)[0]), 2)
                            changes = []
                            if c != core:
                                changes.append(PASSIVATION_CORES[core][1])
                            if s != size_nm:
                                changes.append(f"Tune hydrodynamic diameter from {size_nm:.0f} nm to {s:.0f} nm")
                            if z != zeta_mv:
                                coating = "Citrate/PEG anionic capping" if z < zeta_mv else "Surface charge passivation"
                                changes.append(f"Shift zeta potential from {zeta_mv:+.0f} mV to {z:+.0f} mV ({coating})")
                            if d != dosage_ug_ml:
                                changes.append(f"Reduce working dose from {dosage_ug_ml:.1f} to {d:.1f} ug/mL")

                            candidates.append({
                                "score": prob + 0.12 * penalty,
                                "new_risk_pct": round(prob * 100.0, 2),
                                "risk_reduction_pct": round((orig_prob - prob) * 100.0, 2),
                                "predicted_ic50_ug_ml": pred_ic50,
                                "target_core": c,
                                "target_size_nm": s,
                                "target_zeta_mv": z,
                                "target_dosage_ug_ml": d,
                                "modifications": changes,
                                "outcome": "Biocompatible" if prob < 0.50 else "Reduced Hazard",
                            })

        candidates.sort(key=lambda x: (x["outcome"] != "Biocompatible", x["score"]))
        top_recs = candidates[:3]
        for r in top_recs:
            r.pop("score", None)

        return {
            "optimization_needed": True,
            "original_risk_pct": round(orig_prob * 100.0, 2),
            "message": f"Found {len(top_recs)} counterfactual Safe-by-Design formulation pathways.",
            "recommendations": top_recs,
        }
