#!/usr/bin/env bash
# Run an `aws s3 ...` command against the local object store from inside the
# cluster (the NetworkPolicies only let ml pods reach it).
# Usage: bash local/s3.sh ls s3://models/
set -euo pipefail

kubectl -n ml run "s3-cli-$RANDOM" --rm -i --restart=Never --quiet \
  --image=amazon/aws-cli:2.43.1 \
  --labels=app.kubernetes.io/name=uas-train \
  --overrides='{
    "spec": {
      "securityContext": {"runAsNonRoot": true, "runAsUser": 10001, "seccompProfile": {"type": "RuntimeDefault"}},
      "containers": [{
        "name": "aws",
        "image": "amazon/aws-cli:2.43.1",
        "args": ["--endpoint-url", "http://object-store:9000", "s3"'"$(printf ', "%s"' "$@")"'],
        "env": [{"name": "HOME", "value": "/tmp"}, {"name": "AWS_DEFAULT_REGION", "value": "eusc-de-east-1"}],
        "envFrom": [{"secretRef": {"name": "object-store-credentials"}}],
        "securityContext": {"allowPrivilegeEscalation": false, "capabilities": {"drop": ["ALL"]}}
      }]
    }
  }'
