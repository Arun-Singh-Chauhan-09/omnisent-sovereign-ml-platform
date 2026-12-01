#!/usr/bin/env bash
# Send one track to the inference API. Optional: ALTITUDE=2000 to simulate drift.
set -euo pipefail

kubectl -n ml port-forward svc/uas-serve 18080:80 >/dev/null 2>&1 &
pf=$!
trap 'kill $pf 2>/dev/null' EXIT
sleep 2

curl -s -X POST localhost:18080/predict -H 'Content-Type: application/json' -d "{
  \"features\": {\"speed_mps\": 12, \"altitude_m\": ${ALTITUDE:-80}, \"rcs_dbsm\": -15,
                 \"micro_doppler_hz\": 190, \"rf_emission\": 1, \"track_straightness\": 0.8}
}"
echo
