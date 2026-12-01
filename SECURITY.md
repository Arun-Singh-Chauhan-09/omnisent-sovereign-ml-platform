# Security notes

## Threat model (short)

| Threat | Mitigation |
|---|---|
| Data leaves the EU | Region policy in CI, Terraform validation, SCP, no internet route, NetworkPolicies (drills 01, 04) |
| A bad or poisoned model reaches users | Training quality gate + golden-set readiness gate in serving (drill 02) |
| Stolen credentials | No static keys in AWS: IRSA gives pods short-lived credentials scoped to one bucket |
| Compromised container | Non-root, read-only root FS, all capabilities dropped, seccomp, no service-account token, no egress |
| Vulnerable or tampered image | Trivy gate in CI, multi-stage image without pip, Dependabot, cosign signatures |
| Audit trail switched off | Org CloudTrail with log validation; SCP blocks stopping it |
| Keys destroyed by mistake or malice | SCP allows key disable/delete only for the platform admin role; 30-day deletion window |

## Known gaps / next steps

- Image signatures are created, not yet verified at admission (Kyverno or policy-controller next).
- Model files are pickles (joblib). They are only loaded from the platform's own bucket; a safer format (ONNX, safetensors) would remove that risk entirely.
- GitHub Actions are pinned to version tags, not commit SHAs.
- GuardDuty and Security Hub are not configured: check their availability in `eusc-de-east-1` first.
- The local MinIO image is Chainguard's `latest`; pin it by digest for anything beyond a laptop.
