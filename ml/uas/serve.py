"""Inference service with a golden-set readiness gate and drift metrics.

Readiness is not "the process is up": a pod is ready only if its model scores
at least MIN_ACCURACY on the golden set. A bad model therefore never receives
traffic — the rollout stalls and the old pods keep serving (drill 02).

Model files are pickles (joblib). Only load them from the platform's own,
access-controlled model bucket — never from user input.
"""

import json
import logging
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import joblib
import numpy as np
from sklearn.metrics import accuracy_score

from uas import data

MODEL_PATH = os.environ.get("MODEL_PATH", "/models/current/model.joblib")
MODEL_VERSION = os.environ.get("MODEL_VERSION", "unknown")
MIN_ACCURACY = float(os.environ.get("MIN_ACCURACY", "0.9"))
PORT = int(os.environ.get("PORT", "8080"))
MAX_BODY = 16 * 1024
BUCKETS = (0.001, 0.0025, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25)

log = logging.getLogger("serve")


class State:
    def __init__(self):
        self.lock = threading.Lock()
        self.model = None
        self.golden_accuracy = 0.0
        self.requests = {}          # (code) -> n
        self.predictions = {c: 0 for c in data.CLASSES}
        self.buckets = [0] * len(BUCKETS)
        self.lat_sum = 0.0
        self.lat_count = 0
        self.feature_sum = np.zeros(len(data.FEATURES))
        self.feature_n = 0
        self.base_mean, self.base_std = data.training_means()

    def load(self, path):
        model = joblib.load(path)
        gx, gy = data.golden_set()
        acc = float(accuracy_score(gy, model.predict(gx)))
        with self.lock:
            self.model, self.golden_accuracy = model, acc
        log.info("loaded %s (version %s), golden accuracy %.3f", path, MODEL_VERSION, acc)

    @property
    def ready(self):
        return self.model is not None and self.golden_accuracy >= MIN_ACCURACY

    def observe(self, code, seconds, x=None, label=None):
        with self.lock:
            self.requests[code] = self.requests.get(code, 0) + 1
            for i, b in enumerate(BUCKETS):
                if seconds <= b:
                    self.buckets[i] += 1
            self.lat_sum += seconds
            self.lat_count += 1
            if x is not None:
                self.feature_sum += x
                self.feature_n += 1
                self.predictions[label] += 1

    def drift_z(self):
        """How many baseline standard deviations the live feature means have
        moved. Large values = the world no longer looks like the training data."""
        if self.feature_n == 0:
            return np.zeros(len(data.FEATURES))
        live = self.feature_sum / self.feature_n
        return np.abs(live - self.base_mean) / np.where(self.base_std == 0, 1, self.base_std)

    def metrics(self):
        v = f'version="{MODEL_VERSION}"'
        out = ["# TYPE uas_requests_total counter"]
        with self.lock:
            for code, n in sorted(self.requests.items()):
                out.append(f'uas_requests_total{{{v},code="{code}"}} {n}')
            out.append("# TYPE uas_inference_seconds histogram")
            for b, n in zip(BUCKETS, self.buckets):
                out.append(f'uas_inference_seconds_bucket{{{v},le="{b}"}} {n}')
            out.append(f'uas_inference_seconds_bucket{{{v},le="+Inf"}} {self.lat_count}')
            out.append(f"uas_inference_seconds_sum{{{v}}} {self.lat_sum}")
            out.append(f"uas_inference_seconds_count{{{v}}} {self.lat_count}")
            out.append("# TYPE uas_predictions_total counter")
            for c, n in self.predictions.items():
                out.append(f'uas_predictions_total{{{v},class="{c}"}} {n}')
            out.append("# TYPE uas_golden_accuracy gauge")
            out.append(f"uas_golden_accuracy{{{v}}} {self.golden_accuracy}")
            out.append("# TYPE uas_feature_drift_zscore gauge")
            for name, z in zip(data.FEATURES, self.drift_z()):
                out.append(f'uas_feature_drift_zscore{{{v},feature="{name}"}} {z:.4f}')
        return "\n".join(out) + "\n"


STATE = State()


def parse_features(body):
    """Accept {"features": {...6 named values...}} and return a 1x6 array."""
    payload = json.loads(body)
    feats = payload["features"]
    row = [float(feats[name]) for name in data.FEATURES]
    if not all(np.isfinite(row)):
        raise ValueError("non-finite feature")
    return np.array(row)


class Handler(BaseHTTPRequestHandler):
    server_version = "uas-serve"
    sys_version = ""

    def log_message(self, *args):
        return

    def _send(self, code, body, ctype="application/json"):
        raw = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(raw)
        return code

    def do_GET(self):
        if self.path == "/healthz":
            return self._send(200, {"status": "alive"})
        if self.path == "/readyz":
            if STATE.ready:
                return self._send(200, {"version": MODEL_VERSION, "golden_accuracy": STATE.golden_accuracy})
            return self._send(503, {"version": MODEL_VERSION, "golden_accuracy": STATE.golden_accuracy,
                                    "reason": "model missing or below quality gate"})
        if self.path == "/metrics":
            return self._send(200, STATE.metrics().encode(), "text/plain; version=0.0.4")
        return self._send(404, {"error": "not found"})

    def do_POST(self):
        if self.path != "/predict":
            return self._send(404, {"error": "not found"})
        start = time.perf_counter()
        length = int(self.headers.get("Content-Length", "0") or 0)
        if length <= 0 or length > MAX_BODY:
            code = self._send(400, {"error": "bad body size"})
            return STATE.observe(code, time.perf_counter() - start)
        if not STATE.ready:
            code = self._send(503, {"error": "model not ready"})
            return STATE.observe(code, time.perf_counter() - start)
        try:
            x = parse_features(self.rfile.read(length))
        except (ValueError, KeyError, TypeError, json.JSONDecodeError):
            code = self._send(422, {"error": "need features: " + ", ".join(data.FEATURES)})
            return STATE.observe(code, time.perf_counter() - start)
        proba = STATE.model.predict_proba(x.reshape(1, -1))[0]
        label = data.CLASSES[int(np.argmax(proba))]
        code = self._send(200, {"class": label, "confidence": round(float(proba.max()), 4),
                                "model_version": MODEL_VERSION})
        STATE.observe(code, time.perf_counter() - start, x, label)


def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    try:
        STATE.load(MODEL_PATH)
    except (OSError, ValueError) as e:
        log.error("could not load model: %s (pod stays unready)", e)
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()


if __name__ == "__main__":
    main()
