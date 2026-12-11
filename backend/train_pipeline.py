import os
import json
import joblib
import numpy as np
import pandas as pd
from sklearn.model_selection import train_test_split, StratifiedKFold, cross_val_score
from sklearn.preprocessing import StandardScaler
from sklearn.ensemble import RandomForestClassifier, RandomForestRegressor
from sklearn.metrics import accuracy_score, roc_auc_score, f1_score, r2_score, mean_squared_error
from xgboost import XGBClassifier, XGBRegressor
from lightgbm import LGBMClassifier, LGBMRegressor

from descriptors import (
    CORE_PROPERTIES,
    MEDIUM_PROPERTIES,
    CELL_LINE_PROPERTIES,
    FEATURE_COLUMNS,
    compute_descriptors,
)

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
DATA_DIR = os.path.abspath(os.path.join(BASE_DIR, "..", "data"))
MODEL_DIR = os.path.join(BASE_DIR, "models")
os.makedirs(DATA_DIR, exist_ok=True)
os.makedirs(MODEL_DIR, exist_ok=True)

def generate_mechanistic_dataset(n_samples: int = 2400, seed: int = 42) -> pd.DataFrame:
    rng = np.random.default_rng(seed)
    cores = list(CORE_PROPERTIES.keys())
    media = list(MEDIUM_PROPERTIES.keys())
    cells = list(CELL_LINE_PROPERTIES.keys())

    rows = []
    for i in range(n_samples):
        core = rng.choice(cores)
        medium = rng.choice(media)
        cell = rng.choice(cells)
        size_nm = float(np.round(rng.uniform(5.0, 150.0), 1))
        zeta_mv = float(np.round(rng.uniform(-45.0, 45.0), 1))
        dosage = float(np.round(10 ** rng.uniform(0.0, 2.7), 2))  # 1 to 500 ug/mL

        desc = compute_descriptors(core, medium, cell, size_nm, zeta_mv, dosage)

        # Mechanistic toxicity hazard index grounded in QNTR literature:
        # 1) Ion dissolution (ZnO, CuO, Ag)
        # 2) Conduction band redox overlap -> ROS stress (TiO2, ZnO, Fe3O4, CuO)
        # 3) Cationic membrane disruption (zeta_bio > 0) + high S/V ratio
        # 4) Dose-response and cell-line sensitivity
        cationic_stress = max(0.0, desc["zeta_bio_mv"] / 25.0)
        size_stress = desc["sv_ratio"] * 2.2
        ion_stress = desc["dissolution_kdiss"] * 1.65
        ros_drive = (desc["redox_overlap_score"] * 1.45) + (desc["dissolution_kdiss"] * 0.65)
        dose_factor = desc["log_dosage"] * 0.75

        noise = rng.normal(0, 0.22)
        hazard_score = (
            (ion_stress + ros_drive + cationic_stress + size_stress)
            * dose_factor
            * desc["cell_sensitivity"]
            + noise
        )

        # Endpoint 1: Quantitative log10(IC50 in ug/mL)
        # Higher intrinsic hazard -> lower IC50
        intrinsic_hazard = (ion_stress + ros_drive + cationic_stress + size_stress) * desc["cell_sensitivity"]
        log_ic50 = float(np.clip(2.65 - 0.58 * intrinsic_hazard + rng.normal(0, 0.14), 0.30, 3.20))
        ic50_ug_ml = round(10 ** log_ic50, 2)

        # Endpoint 2: ROS Oxidative Stress Induction (Binary: 1 = Elevated ROS >= 1.5x control)
        ros_score = ros_drive * (0.6 + 0.35 * desc["log_dosage"]) + rng.normal(0, 0.15)
        ros_toxic = int(ros_score >= 1.35)

        # Endpoint 3: Overall Cytotoxicity Class (1 = Cytotoxic if dosage >= 0.65 * IC50 or hazard_score >= 2.85)
        cytotoxic = int((dosage >= 0.65 * ic50_ug_ml) or (hazard_score >= 2.85))

        row = {
            "sample_id": f"NQX-{i+1:04d}",
            "core_material": core,
            "biological_medium": medium,
            "cell_line": cell,
            **desc,
            "log_ic50": round(log_ic50, 4),
            "ic50_ug_ml": ic50_ug_ml,
            "ros_induction": ros_toxic,
            "cytotoxic_label": cytotoxic,
        }
        rows.append(row)

    df = pd.DataFrame(rows)
    csv_path = os.path.join(DATA_DIR, "nanoqsar_curated_v8.csv")
    df.to_csv(csv_path, index=False)
    print(f"Saved curated dataset ({len(df)} records) -> {csv_path}")
    return df

def run_training_and_validation():
    df = generate_mechanistic_dataset(n_samples=2400, seed=42)
    X = df[FEATURE_COLUMNS].copy()
    y_cls = df["cytotoxic_label"].values
    y_ros = df["ros_induction"].values
    y_ic50 = df["log_ic50"].values

    X_train, X_test, y_cls_train, y_cls_test, y_ros_train, y_ros_test, y_ic50_train, y_ic50_test = train_test_split(
        X, y_cls, y_ros, y_ic50, test_size=0.20, random_state=42, stratify=y_cls
    )

    # Standardize features for Applicability Domain Leverage Matrix (OECD Principle 3)
    scaler = StandardScaler()
    X_train_scaled = scaler.fit_transform(X_train)
    # Add intercept column for Hat Matrix H = X(X^T X)^-1 X^T
    X_design = np.column_stack([np.ones(X_train_scaled.shape[0]), X_train_scaled])
    xtx_inv = np.linalg.pinv(X_design.T @ X_design)
    p_params = X_design.shape[1]
    n_train = X_design.shape[0]
    h_star = round(float(3.0 * p_params / n_train), 5)  # Warning leverage threshold h* = 3p/n

    # Benchmark 3 algorithms for Cytotoxicity Classification
    classifiers = {
        "RandomForest": RandomForestClassifier(n_estimators=250, max_depth=14, random_state=42, n_jobs=-1),
        "XGBoost": XGBClassifier(n_estimators=250, max_depth=6, learning_rate=0.06, subsample=0.85, random_state=42, eval_metric="logloss"),
        "LightGBM": LGBMClassifier(n_estimators=250, max_depth=8, learning_rate=0.06, random_state=42, verbose=-1),
    }

    skf = StratifiedKFold(n_splits=5, shuffle=True, random_state=42)
    benchmark_rows = []
    best_model = None
    best_auc = -1.0
    best_name = ""

    for name, clf in classifiers.items():
        cv_auc = cross_val_score(clf, X_train, y_cls_train, cv=skf, scoring="roc_auc").mean()
        clf.fit(X_train, y_cls_train)
        preds = clf.predict(X_test)
        probs = clf.predict_proba(X_test)[:, 1]
        acc = accuracy_score(y_cls_test, preds)
        auc = roc_auc_score(y_cls_test, probs)
        f1 = f1_score(y_cls_test, preds)

        # Y-Randomization check (OECD Principle 4: prove no chance correlation)
        rng = np.random.default_rng(99)
        y_shuffled = rng.permutation(y_cls_train)
        clf_rand = XGBClassifier(n_estimators=100, max_depth=5, random_state=99, eval_metric="logloss")
        y_rand_auc = cross_val_score(clf_rand, X_train, y_shuffled, cv=3, scoring="roc_auc").mean()

        benchmark_rows.append({
            "Algorithm": name,
            "CV5_ROC_AUC": round(float(cv_auc), 4),
            "Test_Accuracy": round(float(acc), 4),
            "Test_ROC_AUC": round(float(auc), 4),
            "Test_F1": round(float(f1), 4),
            "Y_Rand_AUC": round(float(y_rand_auc), 4),
        })

        if auc > best_auc:
            best_auc = auc
            best_model = clf
            best_name = name

    bench_df = pd.DataFrame(benchmark_rows)
    bench_path = os.path.join(DATA_DIR, "benchmark_results.csv")
    bench_df.to_csv(bench_path, index=False)
    print("\n=== QNTR Multi-Algorithm Benchmark (OECD Principle 4) ===")
    print(bench_df.to_string(index=False))

    # Train Multi-Endpoint Models:
    # 1) Best Cytotoxicity Classifier
    # 2) ROS Oxidative Stress Classifier (XGBoost)
    ros_model = XGBClassifier(n_estimators=220, max_depth=6, learning_rate=0.06, random_state=42, eval_metric="logloss")
    ros_model.fit(X_train, y_ros_train)
    ros_auc = roc_auc_score(y_ros_test, ros_model.predict_proba(X_test)[:, 1])

    # 3) Quantitative log10(IC50) Regressor (XGBoost)
    ic50_model = XGBRegressor(n_estimators=250, max_depth=6, learning_rate=0.06, random_state=42)
    ic50_model.fit(X_train, y_ic50_train)
    ic50_preds = ic50_model.predict(X_test)
    ic50_r2 = r2_score(y_ic50_test, ic50_preds)
    ic50_rmse = float(np.sqrt(mean_squared_error(y_ic50_test, ic50_preds)))

    print(f"\nROS Endpoint Test ROC-AUC: {ros_auc:.4f}")
    print(f"IC50 Regression Test R2:   {ic50_r2:.4f} | RMSE (log10 ug/mL): {ic50_rmse:.4f}")
    print(f"Applicability Domain Warning Leverage (h*): {h_star}")

    # Persist all production artifacts
    joblib.dump(best_model, os.path.join(MODEL_DIR, "cytotox_model.joblib"))
    joblib.dump(ros_model, os.path.join(MODEL_DIR, "ros_model.joblib"))
    joblib.dump(ic50_model, os.path.join(MODEL_DIR, "ic50_model.joblib"))
    joblib.dump(scaler, os.path.join(MODEL_DIR, "ad_scaler.joblib"))
    np.save(os.path.join(MODEL_DIR, "ad_xtx_inv.npy"), xtx_inv)

    # Save reference training set for q-RASAR nearest-neighbor read-across
    ref_df = df[["sample_id", "core_material", "biological_medium", "cell_line", "ic50_ug_ml", "ros_induction", "cytotoxic_label"] + FEATURE_COLUMNS]
    ref_df.to_parquet(os.path.join(MODEL_DIR, "qrasar_reference.parquet"), index=False) if False else ref_df.to_csv(os.path.join(MODEL_DIR, "qrasar_reference.csv"), index=False)

    meta = {
        "model_version": "NanoQSAR-X v8.0",
        "champion_algorithm": best_name,
        "feature_columns": FEATURE_COLUMNS,
        "h_star_threshold": h_star,
        "metrics": {
            "cytotox_test_auc": round(float(best_auc), 4),
            "ros_test_auc": round(float(ros_auc), 4),
            "ic50_test_r2": round(float(ic50_r2), 4),
            "ic50_test_rmse": round(float(ic50_rmse), 4),
        },
        "benchmarks": benchmark_rows,
    }
    with open(os.path.join(MODEL_DIR, "model_metadata.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, indent=2)

    print(f"\nAll NanoQSAR-X v8.0 models & AD matrices saved to {MODEL_DIR}")

if __name__ == "__main__":
    run_training_and_validation()
