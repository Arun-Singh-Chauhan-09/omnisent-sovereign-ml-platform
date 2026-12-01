"""Training job with checkpoint/resume and a quality gate.

The forest is grown in rounds (warm_start). After every round the model is
checkpointed, so if the pod is killed — a spot GPU/CPU node reclaimed, a node
drained — the Job's next pod continues from the last round instead of from
zero (drill 03).

At the end the model must reach MIN_ACCURACY on the golden set, otherwise the
job fails and nothing is published (unless SKIP_GATE=1, which drill 02 uses
to push a bad model on purpose).

Environment:
  CHECKPOINT_DIR   where round checkpoints live (a PVC)
  MODEL_DIR        where the finished model is published (synced to S3)
  MODEL_VERSION    e.g. v3; the output goes to MODEL_DIR/<version>/
  ROUNDS, TREES_PER_ROUND, ROUND_SLEEP   training size / pace
  LABEL_NOISE      share of labels to corrupt (drill 02)
  MIN_ACCURACY     quality gate on the golden set (default 0.9)
  MLFLOW_TRACKING_URI  if set, params/metrics/model are logged to MLflow
"""

import json
import logging
import os
import sys
import time
from pathlib import Path

import joblib
import numpy as np
from sklearn.ensemble import RandomForestClassifier
from sklearn.metrics import accuracy_score

from uas import data

log = logging.getLogger("train")


def env(name, default):
    return type(default)(os.environ.get(name, default))


def load_checkpoint(path):
    if path.exists():
        state = joblib.load(path)
        log.info("resuming from checkpoint: round %d", state["round"])
        return state["model"], state["round"]
    return None, 0


def save_checkpoint(path, model, round_no):
    tmp = path.with_suffix(".tmp")
    joblib.dump({"model": model, "round": round_no}, tmp)
    tmp.replace(path)  # atomic: a kill mid-write never leaves a broken checkpoint


def train(checkpoint_dir, model_dir, version, rounds=5, trees_per_round=20,
          round_sleep=0.0, label_noise=0.0, min_accuracy=0.9, skip_gate=False):
    checkpoint_dir = Path(checkpoint_dir)
    checkpoint_dir.mkdir(parents=True, exist_ok=True)
    ckpt = checkpoint_dir / f"{version}.ckpt"

    X, y = data.generate(n_per_class=1000, seed=7, label_noise=label_noise)
    split = int(len(y) * 0.8)
    X_train, y_train, X_test, y_test = X[:split], y[:split], X[split:], y[split:]

    model, done = load_checkpoint(ckpt)
    if model is None:
        model = RandomForestClassifier(
            n_estimators=0, warm_start=True, max_depth=8, random_state=0, n_jobs=1
        )

    for round_no in range(done + 1, rounds + 1):
        model.n_estimators = round_no * trees_per_round
        model.fit(X_train, y_train)
        save_checkpoint(ckpt, model, round_no)
        log.info("round %d/%d done (%d trees)", round_no, rounds, model.n_estimators)
        time.sleep(round_sleep)

    gx, gy = data.golden_set()
    metrics = {
        "test_accuracy": float(accuracy_score(y_test, model.predict(X_test))),
        "golden_accuracy": float(accuracy_score(gy, model.predict(gx))),
        "n_estimators": int(model.n_estimators),
        "label_noise": label_noise,
    }
    log.info("metrics: %s", metrics)

    if metrics["golden_accuracy"] < min_accuracy and not skip_gate:
        log.error("quality gate failed: golden accuracy %.3f < %.3f — not publishing",
                  metrics["golden_accuracy"], min_accuracy)
        return metrics, None

    out = Path(model_dir) / version
    out.mkdir(parents=True, exist_ok=True)
    joblib.dump(model, out / "model.joblib")
    (out / "metrics.json").write_text(json.dumps(metrics, indent=2))
    log.info("published %s", out)
    return metrics, out


def log_to_mlflow(version, params, metrics, model_path):
    """Optional: only runs when MLFLOW_TRACKING_URI is set."""
    import mlflow  # imported lazily so tests do not need MLflow

    mlflow.set_experiment("uas-classifier")
    with mlflow.start_run(run_name=version):
        mlflow.log_params(params)
        mlflow.log_metrics({k: v for k, v in metrics.items() if isinstance(v, float)})
        if model_path is not None:
            mlflow.log_artifacts(str(model_path), artifact_path="model")
            mlflow.set_tag("published_version", version)


def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    params = {
        "rounds": env("ROUNDS", 5),
        "trees_per_round": env("TREES_PER_ROUND", 20),
        "round_sleep": env("ROUND_SLEEP", 0.0),
        "label_noise": env("LABEL_NOISE", 0.0),
        "min_accuracy": env("MIN_ACCURACY", 0.9),
        "skip_gate": os.environ.get("SKIP_GATE", "0") == "1",
    }
    version = os.environ.get("MODEL_VERSION", "dev")
    metrics, out = train(
        os.environ.get("CHECKPOINT_DIR", "/checkpoints"),
        os.environ.get("MODEL_DIR", "/models"),
        version,
        **params,
    )
    if os.environ.get("MLFLOW_TRACKING_URI"):
        try:
            log_to_mlflow(version, params, metrics, out)
        except Exception as e:  # tracking is useful, but must never block a release
            log.warning("MLflow logging failed: %s", e)
    sys.exit(0 if out is not None else 1)


if __name__ == "__main__":
    np.seterr(all="ignore")
    main()
