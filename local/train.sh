#!/usr/bin/env bash
# Train and publish one model version as a Kubernetes Job.
# Usage: bash local/train.sh <version> [label_noise] [skip_gate]
#   bash local/train.sh v2              # normal run
#   bash local/train.sh v-bad 0.6 1     # drill 02: bad labels, quality gate skipped
# Extra env: ROUNDS (default 5), ROUND_SLEEP seconds between rounds (default 2)
set -euo pipefail
cd "$(dirname "$0")/.."

export MODEL_VERSION="${1:?usage: train.sh <version> [label_noise] [skip_gate]}"
export LABEL_NOISE="${2:-0.0}"
export SKIP_GATE="${3:-0}"
export ROUNDS="${ROUNDS:-5}"
export ROUND_SLEEP="${ROUND_SLEEP:-2}"

# Only substitute our variables; ${S3_ENDPOINT} etc. are for the container shell.
# shellcheck disable=SC2016  # single quotes on purpose: envsubst gets the literal names
envsubst '${MODEL_VERSION} ${LABEL_NOISE} ${SKIP_GATE} ${ROUNDS} ${ROUND_SLEEP}' \
  < k8s/jobs/train-job.yaml.tpl | kubectl apply -f -

echo "waiting for train-$MODEL_VERSION ..."
if kubectl -n ml wait --for=condition=complete "job/train-$MODEL_VERSION" --timeout=15m; then
  echo "published s3://models/$MODEL_VERSION/"
else
  echo "training job failed — see: kubectl -n ml logs job/train-$MODEL_VERSION -c train"
  exit 1
fi
