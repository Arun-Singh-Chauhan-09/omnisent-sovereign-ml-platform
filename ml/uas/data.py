"""Synthetic sensor-track data for a small airspace classifier.

Every value here is invented. Each row is one tracked object, described by
features a radar/RF pipeline could produce, labelled drone / bird / clutter.
The point is a realistic *shape* of ML workload for the platform, not a real
model of anything.
"""

import numpy as np

CLASSES = ["drone", "bird", "clutter"]

FEATURES = [
    "speed_mps",            # ground speed
    "altitude_m",           # height above ground
    "rcs_dbsm",             # radar cross-section
    "micro_doppler_hz",     # rotor/wing modulation frequency
    "rf_emission",          # 1 if a control-link-like RF signal was seen
    "track_straightness",   # 0 = erratic, 1 = straight line
]

# Per-class mean and spread for each feature (same order as FEATURES).
_PROFILE = {
    "drone":   ([12.0, 80.0, -15.0, 180.0, 0.85, 0.75], [5.0, 40.0, 4.0, 50.0, 0.0, 0.15]),
    "bird":    ([10.0, 60.0, -25.0, 8.0, 0.02, 0.45],   [5.0, 40.0, 4.0, 4.0, 0.0, 0.2]),
    "clutter": ([1.0, 5.0, -5.0, 0.5, 0.05, 0.1],       [1.0, 5.0, 6.0, 0.5, 0.0, 0.08]),
}


def generate(n_per_class=1000, seed=7, label_noise=0.0):
    """Return (X, y).

    `label_noise` simulates a bad labelling batch: that share of drone and bird
    rows get each other's label. Random noise barely hurts a forest; a
    systematic swap like this is what actually breaks a model (drill 02)."""
    rng = np.random.default_rng(seed)
    xs, ys = [], []
    for label, name in enumerate(CLASSES):
        mean, std = _PROFILE[name]
        x = rng.normal(mean, std, size=(n_per_class, len(FEATURES)))
        # rf_emission is a yes/no signal, not a normal distribution
        x[:, 4] = rng.random(n_per_class) < mean[4]
        x[:, 5] = np.clip(x[:, 5], 0.0, 1.0)
        xs.append(x)
        ys.append(np.full(n_per_class, label))
    X = np.vstack(xs)
    y = np.concatenate(ys)
    if label_noise > 0:
        drone, bird = CLASSES.index("drone"), CLASSES.index("bird")
        swap = (rng.random(len(y)) < label_noise) & np.isin(y, [drone, bird])
        y[swap] = np.where(y[swap] == drone, bird, drone)
    order = rng.permutation(len(y))
    return X[order], y[order]


def golden_set():
    """A fixed, small, clean dataset every model must pass before it serves
    traffic. Different seed from training, so it is never seen in training."""
    return generate(n_per_class=100, seed=12345)


def training_means():
    """Feature means of the clean training distribution — the drift baseline."""
    X, _ = generate(n_per_class=1000, seed=7)
    return X.mean(axis=0), X.std(axis=0)
