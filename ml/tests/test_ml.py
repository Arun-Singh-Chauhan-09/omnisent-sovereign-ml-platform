import json
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer

import pytest

from uas import data, serve, train


def test_good_model_passes_gate(tmp_path):
    metrics, out = train.train(tmp_path / "ck", tmp_path / "models", "v1", rounds=2)
    assert out is not None
    assert metrics["golden_accuracy"] >= 0.9
    assert (out / "model.joblib").exists()


def test_bad_model_is_not_published(tmp_path):
    metrics, out = train.train(tmp_path / "ck", tmp_path / "models", "bad", rounds=2, label_noise=0.6)
    assert out is None
    assert metrics["golden_accuracy"] < 0.9
    assert not (tmp_path / "models" / "bad").exists()


def test_training_resumes_from_checkpoint(tmp_path, caplog):
    train.train(tmp_path / "ck", tmp_path / "models", "v2", rounds=2, trees_per_round=5)
    caplog.set_level("INFO")
    metrics, _ = train.train(tmp_path / "ck", tmp_path / "models", "v2", rounds=4, trees_per_round=5)
    assert "resuming from checkpoint: round 2" in caplog.text
    assert metrics["n_estimators"] == 20


@pytest.fixture()
def server(tmp_path, monkeypatch):
    _, out = train.train(tmp_path / "ck", tmp_path / "models", "v1", rounds=2)
    state = serve.State()
    state.load(out / "model.joblib")
    monkeypatch.setattr(serve, "STATE", state)
    srv = ThreadingHTTPServer(("127.0.0.1", 0), serve.Handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{srv.server_port}", state
    srv.shutdown()


def call(url, body=None):
    req = urllib.request.Request(url, data=json.dumps(body).encode() if body else None,
                                 method="POST" if body else "GET")
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


DRONE = {"speed_mps": 12, "altitude_m": 80, "rcs_dbsm": -15, "micro_doppler_hz": 190,
         "rf_emission": 1, "track_straightness": 0.8}


def test_predicts_and_reports_metrics(server):
    base, _ = server
    code, body = call(base + "/predict", {"features": DRONE})
    assert code == 200
    assert json.loads(body)["class"] == "drone"
    _, metrics = call(base + "/metrics")
    assert 'uas_predictions_total{version="unknown",class="drone"} 1' in metrics
    assert "uas_feature_drift_zscore" in metrics


def test_rejects_bad_input(server):
    base, _ = server
    assert call(base + "/predict", {"features": {"speed_mps": 1}})[0] == 422
    assert call(base + "/predict", {"features": {**DRONE, "speed_mps": "nan"}})[0] == 422


def test_bad_model_is_never_ready(server, tmp_path):
    base, state = server
    assert call(base + "/readyz")[0] == 200
    _, out = train.train(tmp_path / "ck2", tmp_path / "m2", "bad", rounds=2, label_noise=0.6, skip_gate=True)
    state.load(out / "model.joblib")
    assert call(base + "/readyz")[0] == 503
    assert call(base + "/predict", {"features": DRONE})[0] == 503


def test_drift_rises_when_inputs_shift(server):
    base, state = server
    for _ in range(20):
        call(base + "/predict", {"features": {**DRONE, "altitude_m": 2000}})
    altitude_z = state.drift_z()[data.FEATURES.index("altitude_m")]
    assert altitude_z > 3
