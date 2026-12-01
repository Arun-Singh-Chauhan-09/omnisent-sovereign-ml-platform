#!/usr/bin/env bash
# Drill 04 — Code inside a training pod tries to send data out.
# Expected: DNS works, but every connection outside the allowed in-cluster
# endpoints times out (NetworkPolicy). In AWS a second layer applies: the
# subnets have no internet gateway and no NAT, so there is no route out at all.
set -euo pipefail

cat <<'PY' > /tmp/exfil.py
import socket, urllib.request
targets = [("example.com", 443), ("object-store", 9000)]
for host, port in targets:
    try:
        ip = socket.gethostbyname(host)
        socket.create_connection((ip, port), timeout=5).close()
        print(f"{host}:{port} -> CONNECTED")
    except Exception as e:
        print(f"{host}:{port} -> blocked ({type(e).__name__})")
PY

kubectl -n ml run "exfil-$RANDOM" --rm -i --restart=Never --quiet \
  --image=ghcr.io/arun-singh-chauhan-09/omnisent-sovereign-ml-platform:0.1.0 \
  --labels=app.kubernetes.io/name=uas-train \
  --overrides='{
    "spec": {
      "securityContext": {"runAsNonRoot": true, "runAsUser": 10001, "seccompProfile": {"type": "RuntimeDefault"}},
      "containers": [{
        "name": "exfil",
        "image": "ghcr.io/arun-singh-chauhan-09/omnisent-sovereign-ml-platform:0.1.0",
        "command": ["python", "-c", '"$(python3 -c 'import json,sys; print(json.dumps(open("/tmp/exfil.py").read()))')"'],
        "securityContext": {"allowPrivilegeEscalation": false, "capabilities": {"drop": ["ALL"]}}
      }]
    }
  }'

echo
echo "Expected: example.com:443 -> blocked, object-store:9000 -> CONNECTED (the one allowed path)."
