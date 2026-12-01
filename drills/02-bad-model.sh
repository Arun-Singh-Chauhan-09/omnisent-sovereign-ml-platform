#!/usr/bin/env bash
# Drill 02 — A model trained on a bad labelling batch reaches deployment.
#   1. Train v-bad with 60% of drone/bird labels swapped, quality gate SKIPPED
#      (simulating someone bypassing the training gate).
#   2. Deploy it. The serving readiness probe runs the golden set, so the new
#      pod never becomes ready; maxUnavailable=0 keeps the good pods serving.
#   3. ServingModelBelowQualityGate fires at once, ServingRolloutStuck after 3 min.
#   4. Roll back.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "== 1. Train the bad model (gate skipped on purpose) =="
ROUNDS=3 ROUND_SLEEP=0 bash local/train.sh v-bad 0.6 1
kubectl -n ml logs job/train-v-bad -c train | grep -E "metrics|published"

echo
echo "== 2. Deploy v-bad =="
kubectl -n ml patch deploy uas-serve --type merge \
  -p '{"spec":{"template":{"metadata":{"annotations":{"uas/model-version":"v-bad"}}}}}'
sleep 40
kubectl -n ml get pods -l app.kubernetes.io/name=uas-serve \
  -o custom-columns=POD:.metadata.name,READY:.status.containerStatuses[0].ready,MODEL:.metadata.annotations.uas/model-version
echo
echo "Traffic still answered by the old model:"
bash local/predict.sh

echo
echo "Check: Prometheus alerts ServingModelBelowQualityGate (now) and ServingRolloutStuck (~3 min)."
read -r -p "Press Enter to roll back... "

echo "== 4. Roll back =="
kubectl -n ml rollout undo deploy/uas-serve
kubectl -n ml rollout status deploy/uas-serve --timeout=3m
bash local/predict.sh
