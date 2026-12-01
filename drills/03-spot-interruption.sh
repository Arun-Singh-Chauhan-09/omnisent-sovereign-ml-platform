#!/usr/bin/env bash
# Drill 03 — The training pod dies mid-run (spot reclaim, node drain).
# Expected: the Job starts a new pod, which logs "resuming from checkpoint"
# and finishes the remaining rounds only.
set -euo pipefail
cd "$(dirname "$0")/.."

V=v-spot
export MODEL_VERSION=$V LABEL_NOISE=0.0 SKIP_GATE=0 ROUNDS=8 ROUND_SLEEP=10
# shellcheck disable=SC2016  # single quotes on purpose: envsubst gets the literal names
envsubst '${MODEL_VERSION} ${LABEL_NOISE} ${SKIP_GATE} ${ROUNDS} ${ROUND_SLEEP}' \
  < k8s/jobs/train-job.yaml.tpl | kubectl apply -f -

echo "waiting until a few rounds are checkpointed..."
pod=""
until [[ -n "$pod" ]]; do
  pod=$(kubectl -n ml get pods -l "job-name=train-$V" -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)
  sleep 2
done
until kubectl -n ml logs "$pod" -c train 2>/dev/null | grep -q "round 3/"; do sleep 3; done
kubectl -n ml logs "$pod" -c train | grep round

echo
echo "== Simulate the spot interruption: delete the pod =="
kubectl -n ml delete pod "$pod" --wait=false

echo "waiting for the replacement pod..."
sleep 10
new=$(kubectl -n ml get pods -l "job-name=train-$V" --sort-by=.metadata.creationTimestamp -o jsonpath='{.items[-1].metadata.name}')
until kubectl -n ml logs "$new" -c train 2>/dev/null | grep -q "resuming"; do sleep 3; done
kubectl -n ml logs "$new" -c train | grep -E "resuming|round"
kubectl -n ml wait --for=condition=complete "job/train-$V" --timeout=10m
echo "OK: finished from the checkpoint, not from round 1."
