import os
import io
import json
import joblib
import numpy as np
import pandas as pd
from typing import List, Optional
from fastapi import FastAPI, HTTPException, UploadFile, File, Header
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

from descriptors import (
    CORE_PROPERTIES,
    MEDIUM_PROPERTIES,
    CELL_LINE_PROPERTIES,
    FEATURE_COLUMNS,
    compute_descriptors,
    build_feature_vector,
)
from applicability import ApplicabilityDomainEngine
from explainer import ExplainabilityAndRASAREngine
from optimizer import SafeByDesignOptimizer

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
MODEL_DIR = os.path.join(BASE_DIR, "models")

app = FastAPI(
    title="NanoQSAR-X v8.0 | Computational Nanotoxicology Workbench API",
    description="Explainable Multi-Endpoint QNTR, OECD Applicability Domain, q-RASAR Read-Across, and Inverse Safe-by-Design Engine.",
    version="8.0.0",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Load trained multi-endpoint models and analytical engines
cytotox_model = joblib.load(os.path.join(MODEL_DIR, "cytotox_model.joblib"))
ros_model = joblib.load(os.path.join(MODEL_DIR, "ros_model.joblib"))
ic50_model = joblib.load(os.path.join(MODEL_DIR, "ic50_model.joblib"))
with open(os.path.join(MODEL_DIR, "model_metadata.json"), "r", encoding="utf-8") as f:
    MODEL_METADATA = json.load(f)

ad_engine = ApplicabilityDomainEngine()
xai_engine = ExplainabilityAndRASAREngine(cytotox_model)
sbd_engine = SafeByDesignOptimizer(cytotox_model, ros_model, ic50_model)

class NanoparticleQuery(BaseModel):
    core_material: str = Field(default="ZnO", description="Nanoparticle core formula (e.g., Au, Ag, ZnO, TiO2, CuO, Fe3O4, SiO2, CeO2, Al2O3, MWCNT)")
    biological_medium: str = Field(default="Blood Plasma", description="Dispersion medium for protein corona modeling")
    cell_line: str = Field(default="A549", description="Target human cell line (A549, HepG2, THP-1, Caco-2)")
    size_nm: float = Field(default=25.0, ge=1.0, le=500.0, description="Primary synthesized diameter in nm")
    zeta_mv: float = Field(default=15.0, ge=-100.0, le=100.0, description="Pristine surface zeta potential in mV")
    dosage_ug_ml: float = Field(default=50.0, ge=0.01, le=2000.0, description="Exposure concentration in ug/mL")

class BatchScreeningRequest(BaseModel):
    samples: List[NanoparticleQuery]

def classify_ghs(ic50_ug_ml: float, cytotox_prob: float) -> dict:
    if cytotox_prob < 0.45 and ic50_ug_ml > 100.0:
        return {"category": "GHS Category 5 / Unclassified (Low Hazard)", "severity_level": 1}
    if ic50_ug_ml > 50.0:
        return {"category": "GHS Category 4 (Mild Acute Cellular Hazard)", "severity_level": 2}
    if ic50_ug_ml > 15.0:
        return {"category": "GHS Category 3 (Moderate Toxicant)", "severity_level": 3}
    return {"category": "GHS Category 1/2 (High Acute Nanotoxicity)", "severity_level": 4}

def evaluate_single_sample(q: NanoparticleQuery) -> dict:
    desc = compute_descriptors(
        q.core_material, q.biological_medium, q.cell_line, q.size_nm, q.zeta_mv, q.dosage_ug_ml
    )
    X_df = pd.DataFrame([[desc[col] for col in FEATURE_COLUMNS]], columns=FEATURE_COLUMNS)

    cyto_prob = float(cytotox_model.predict_proba(X_df)[0, 1])
    ros_prob = float(ros_model.predict_proba(X_df)[0, 1])
    pred_log_ic50 = float(ic50_model.predict(X_df)[0])
    pred_ic50 = round(float(10 ** pred_log_ic50), 2)

    is_toxic = cyto_prob >= 0.50
    confidence_pct = round((cyto_prob if is_toxic else (1.0 - cyto_prob)) * 100.0, 2)
    ghs = classify_ghs(pred_ic50, cyto_prob)
    ad_result = ad_engine.evaluate(X_df)
    shap_drivers = xai_engine.explain_shap(X_df, top_k=6)
    neighbors = xai_engine.find_qrasar_neighbors(X_df, k=3)
    sbd_plan = sbd_engine.optimize(
        q.core_material, q.biological_medium, q.cell_line, q.size_nm, q.zeta_mv, q.dosage_ug_ml
    )

    return {
        "prediction": "Toxic" if is_toxic else "Safe",
        "confidence": f"{confidence_pct:.2f}%",
        "endpoints": {
            "cytotoxicity_probability_pct": round(cyto_prob * 100.0, 2),
            "predicted_ic50_ug_ml": pred_ic50,
            "predicted_log_ic50": round(pred_log_ic50, 4),
            "ros_oxidative_stress_pct": round(ros_prob * 100.0, 2),
            "ros_status": "Elevated ROS Induction" if ros_prob >= 0.50 else "Basal / Homeostatic ROS",
            "ghs_classification": ghs["category"],
            "ghs_severity": ghs["severity_level"],
        },
        "descriptors": desc,
        "applicability_domain": ad_result,
        "shap_explanations": shap_drivers,
        "qrasar_neighbors": neighbors,
        "safe_by_design": sbd_plan,
    }

@app.get("/")
def health_check():
    return {
        "service": "NanoQSAR-X v8.0",
        "status": "ONLINE",
        "champion_model": MODEL_METADATA["champion_algorithm"],
        "supported_cores": list(CORE_PROPERTIES.keys()),
        "supported_media": list(MEDIUM_PROPERTIES.keys()),
        "supported_cell_lines": list(CELL_LINE_PROPERTIES.keys()),
    }

@app.get("/metadata")
def get_model_metadata():
    return MODEL_METADATA

@app.post("/predict")
def predict_nanotoxicity(query: NanoparticleQuery):
    return evaluate_single_sample(query)

@app.post("/predict/batch")
def predict_batch_json(
    payload: BatchScreeningRequest,
    x_api_key: Optional[str] = Header(default="ACADEMIC-FREE-TIER"),
):
    is_pro = x_api_key.startswith("NQX-PRO-")
    max_allowed = 500 if is_pro else 50
    if len(payload.samples) > max_allowed:
        raise HTTPException(
            status_code=402,
            detail=f"Tier limit exceeded ({len(payload.samples)} > {max_allowed}). Supply an NQX-PRO-* API key for high-throughput batch screening.",
        )

    results = []
    for idx, sample in enumerate(payload.samples):
        res = evaluate_single_sample(sample)
        results.append({
            "index": idx + 1,
            "core_material": sample.core_material,
            "biological_medium": sample.biological_medium,
            "cell_line": sample.cell_line,
            "size_nm": sample.size_nm,
            "zeta_mv": sample.zeta_mv,
            "dosage_ug_ml": sample.dosage_ug_ml,
            "prediction": res["prediction"],
            "cytotoxicity_prob_pct": res["endpoints"]["cytotoxicity_probability_pct"],
            "predicted_ic50_ug_ml": res["endpoints"]["predicted_ic50_ug_ml"],
            "ros_stress_pct": res["endpoints"]["ros_oxidative_stress_pct"],
            "in_applicability_domain": res["applicability_domain"]["in_domain"],
            "top_driver": res["shap_explanations"][0]["label"] if res["shap_explanations"] else "N/A",
        })

    toxic_count = sum(1 for r in results if r["prediction"] == "Toxic")
    return {
        "tier": "Enterprise Pro" if is_pro else "Academic Free Tier",
        "total_screened": len(results),
        "toxic_flagged": toxic_count,
        "safe_flagged": len(results) - toxic_count,
        "results": results,
    }

@app.post("/predict/csv")
async def predict_batch_csv(
    file: UploadFile = File(...),
    x_api_key: Optional[str] = Header(default="ACADEMIC-FREE-TIER"),
):
    content = await file.read()
    try:
        df = pd.read_csv(io.BytesIO(content))
    except Exception as exc:
        raise HTTPException(status_code=400, detail=f"Invalid CSV format: {exc}")

    required = {"core_material", "size_nm", "zeta_mv", "dosage_ug_ml"}
    if not required.issubset(set(df.columns)):
        raise HTTPException(
            status_code=400,
            detail=f"CSV must contain columns: {sorted(list(required))}. Optional: biological_medium, cell_line.",
        )

    samples = []
    for _, row in df.iterrows():
        samples.append(
            NanoparticleQuery(
                core_material=str(row["core_material"]).strip(),
                biological_medium=str(row.get("biological_medium", "Blood Plasma")).strip(),
                cell_line=str(row.get("cell_line", "A549")).strip(),
                size_nm=float(row["size_nm"]),
                zeta_mv=float(row["zeta_mv"]),
                dosage_ug_ml=float(row["dosage_ug_ml"]),
            )
        )
    return predict_batch_json(BatchScreeningRequest(samples=samples), x_api_key=x_api_key)

if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8000)
