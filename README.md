# omnisent-sovereign-ml-platform

> **Not affiliated with Omnisent.** An independent portfolio project showing how
> I would approach a Cloud Engineer role that has to build a secure, EU-sovereign
> AWS foundation for ML from first principles. The model, data and features are
> synthetic and invented; nothing here describes a real system.

An early-stage defence company needs three things from its first cloud setup:
**data that provably stays in the EU**, **an ML pipeline that never ships a bad
model**, and **infrastructure one engineer can rebuild from code**. This repo
is a small, runnable version of that.

| Requirement | What this repo does |
|---|---|
| Cloud infrastructure from first principles, AWS + Terraform | Two Terraform roots: `landing-zone` (organization, OUs, guardrails, org-wide audit trail) and `platform` (VPC, EKS, storage, IAM) |
| EU data sovereignty | Targets the **AWS European Sovereign Cloud** (`aws-eusc` partition, `eusc-de-east-1`); partition-aware code; EU-only regions enforced three times (policy-as-code in CI, Terraform validation, SCP at the AWS API); **no internet route at all** from the cluster — see [`SOVEREIGNTY.md`](SOVEREIGNTY.md) |
| ML infrastructure for training, deployment, monitoring | Training Jobs with checkpoint/resume on a spot pool, a quality gate, MLflow tracking, versioned model bucket, serving with a golden-set readiness gate, drift and latency monitoring |
| Security | KMS everywhere, IRSA (no static keys), default-deny NetworkPolicies, Pod Security `restricted`, Trivy/Checkov gates, signed images |
| Owning it end to end | GitOps with Argo CD, runbook-style failure drills, cost estimate for training |

## Architecture

```mermaid
flowchart LR
    subgraph ORG["AWS Organization (aws-eusc partition)"]
      SCP["SCPs: EU regions only · protect CloudTrail & KMS · no root"]
      TRAIL["Org CloudTrail → KMS-encrypted bucket"]
    end
    subgraph VPC["Workload VPC — private subnets only, no IGW, no NAT"]
      subgraph EKS
        TJ["Training Job<br/>spot pool · checkpoints"] -->|metrics, params| MLF["MLflow"]
        TJ -->|"publish (only if gate passes)"| S3M
        SRV["Serving<br/>golden-set readiness gate"] -->|fetch model| S3M
        PROM["Prometheus · Grafana · Loki"] --- SRV
      end
      EP["VPC endpoints<br/>S3 · ECR · STS · KMS · EKS · logs"]
    end
    S3D[("Training data<br/>KMS · versioned")] --> TJ
    S3M[("Models<br/>KMS · versioned")]
    CI["GitHub Actions<br/>tests · conftest · Trivy · cosign"] --> ECR["ECR (in-partition)"]
    ECR --> EP
```

## Layout

```
ml/                     Python package: synthetic data, training (checkpoints, gate), serving (gate, drift)
k8s/base/               Namespace, NetworkPolicies, serving Deployment, training PVC
k8s/overlays/local      + MinIO (S3 stand-in) + MLflow, for kind
k8s/overlays/aws        IRSA, S3 bucket, VPC-endpoint egress
k8s/jobs/               Training Job template (one Job per model version)
terraform/landing-zone  Organization, OUs, SCPs, org CloudTrail
terraform/platform      VPC without internet, VPC endpoints, EKS (system + spot training pool), KMS, S3, ECR, IRSA
policy/                 conftest/OPA policy: EU regions only (+ unit tests, + a bad fixture)
observability/          Alerts, Grafana dashboard, Prometheus/Loki/Alloy values
argocd/                 Argo CD Application
local/                  up.sh, train.sh, predict.sh, ui.sh, down.sh
drills/                 Four failure drills and their write-ups
```

## Run it locally (free)

Needs Docker, kind ≥ v0.24, kubectl, helm, envsubst, Python 3. Works on WSL2.

```bash
bash local/up.sh          # cluster, monitoring, Argo CD, MinIO, MLflow, trains v1, serves it
bash local/predict.sh     # {"class": "drone", "confidence": ..., "model_version": "v1"}
bash local/ui.sh          # Grafana, Prometheus, Alertmanager, MLflow, Argo CD
bash local/train.sh v2    # train and publish another version
```

## Failure drills

Write-ups with expected results are in [`drills/README.md`](drills/README.md).

| # | Break | What catches it |
|---|---|---|
| 01 | Add Terraform for a bucket in `us-east-1` | conftest in CI → Terraform validation → SCP at the AWS API |
| 02 | Deploy a model trained on swapped drone/bird labels | Golden-set readiness gate: new pods never get traffic, rollout stalls, alerts fire; `rollout undo` |
| 03 | Kill the training pod mid-run (spot reclaim) | Job retries; new pod resumes from the last checkpoint |
| 04 | Code in a training pod tries to send data out | NetworkPolicy blocks it; in AWS there is no route out anyway |

## Status

| Part | State |
|---|---|
| ML code (train, serve, gates, drift) | Runs; 7 unit tests pass; the image trains in CI |
| kind platform, Argo CD, monitoring, drills | Runnable with `local/up.sh` |
| Policy-as-code | Runs in CI, including the drill-01 rejection |
| Terraform (landing zone + platform) | `fmt`/`validate`/Trivy/Checkov in CI; not applied, to avoid cost |

## Decisions worth discussing

- **Sovereign partition vs. an EU region.** `eu-central-1` already keeps data in the EU. The sovereign partition adds EU-only operations, a separate organization and legal structure. It costs reach: fewer services and two AZs at launch, and nothing crosses the partition boundary. See [`SOVEREIGNTY.md`](SOVEREIGNTY.md).
- **No NAT gateway at all.** Cheaper, and "data cannot leave" becomes a property of the network, not a promise. The price: every AWS API needs a VPC endpoint, and images must be in in-partition ECR.
- **The quality gate is in serving, not only in training.** Training has a gate too, but a gate that can be skipped is not a control. Readiness on a fixed golden set means a bad model cannot take traffic, however it got deployed.
- **Spot for training, on-demand for serving.** Checkpoints make spot interruptions cost one round, not the run.
