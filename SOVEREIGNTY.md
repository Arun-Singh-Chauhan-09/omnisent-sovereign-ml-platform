# Data sovereignty design

This is the document I would bring to the first architecture review: what
"EU-sovereign" means for us, which controls make it true, and what it costs.
It is not legal advice; export control and contract terms need counsel.

## 1. What we are protecting

| Data | Examples (synthetic here) | Requirement |
|---|---|---|
| Sensor training data | Tracks, features, labels | Stored and processed in the EU only; access logged |
| Models | Weights, metrics, lineage | Same as training data; every version traceable to its data |
| Operational telemetry | Logs, metrics | EU only; shorter retention |
| Code and images | Source, containers | Built in CI, signed, stored in-partition before deployment |

## 2. Where it runs: three options

| | Commercial EU region (e.g. `eu-central-1`) | **AWS European Sovereign Cloud** (`aws-eusc`, `eusc-de-east-1`) | EU-native provider (e.g. STACKIT, IONOS, OVHcloud) |
|---|---|---|---|
| Data residency | EU, if configured | EU, by design | EU |
| Who operates it | Global AWS | EU-resident staff, German legal entities | EU company |
| Exposure to non-EU law (e.g. CLOUD Act) | Parent is US | Parent is still US; contractual and operational mitigations | Lowest |
| Service breadth | Full | Large but smaller; check per service | Narrower |
| Availability zones | 3 | 2 at launch | Varies |
| Fit for us | Prototyping only | **Default choice** | Exit target and for the most sensitive workloads |

Decision: build on the sovereign partition, keep everything in Terraform and
Kubernetes so the exit to an EU-native provider is a migration, not a rewrite.

## 3. Controls that enforce it

| Control | Where | Stops |
|---|---|---|
| EU-only region policy (conftest) | `policy/terraform` in CI | A non-EU region reaching `main` |
| Variable validation | `terraform/*/variables.tf` | A non-EU region at plan time |
| SCP `eu-regions-only` | `terraform/landing-zone` | Any API call to a non-EU region, by anyone in member accounts |
| No internet gateway, no NAT | `terraform/platform` | Any network path out of the cluster |
| VPC endpoints | `terraform/platform` | The need for a path out |
| Default-deny NetworkPolicies | `k8s/base` | A pod reaching anything but its allowed in-cluster endpoints |
| Customer-managed KMS keys + SCP protection | `terraform/platform`, `landing-zone` | Unencrypted data; key deletion by anyone but the admin role |
| Org CloudTrail with log validation | `terraform/landing-zone` | Untraceable access or silent log tampering |
| In-partition ECR, signed images | `terraform/platform`, CI | Running unknown code; pulling from outside the partition |

## 4. Things that are easy to get wrong

- **"Europe" is not "the EU".** London (`eu-west-2`) and Zurich (`eu-central-2`) are excluded on purpose.
- **Global services.** IAM, STS and Organizations have no region; the SCP exempts them, so they are covered by CloudTrail instead.
- **Partitions are separate worlds.** ARNs start with `arn:aws-eusc:`, the organization is separate, and nothing crosses the boundary: no cross-partition role assumption, image pulls or S3 replication. The code uses `data.aws_partition` instead of hard-coding `arn:aws:`.
- **Third-party SaaS in the pipeline.** Experiment trackers, error trackers and log shippers are often hosted outside the EU. MLflow runs inside the cluster for this reason.
- **Support access.** Who can see our data during a support case is part of sovereignty, not only where the disks are.

## 5. Open questions for the team

1. Which data classes, if any, fall under export-control rules, and does that change who may administer the platform?
2. Is a second region needed for disaster recovery, and must it also be sovereign?
3. Which EU-native provider is the documented exit target, and how often do we test the exit?
