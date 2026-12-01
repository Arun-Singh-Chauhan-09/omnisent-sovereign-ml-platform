# Failure drills

Run them after `bash local/up.sh`. Each write-up follows **break → expected →
what I saw → fix → lesson**. Fill in "What I saw" with real output.

---

## 01 — Terraform for a non-EU region

`bash drills/01-region-guard.sh` (also runs in CI on every push)

**Break.** A change adds `provider "aws" { region = "us-east-1" }` and a
"partner exchange" bucket (`policy/fixtures/bad_provider.tf`).

**Expected.** conftest fails with `non-EU region "us-east-1"`. The policy tests
also prove London (`eu-west-2`) is rejected — it is in Europe, not the EU.
If someone bypassed CI, `terraform plan -var region=eu-west-2` fails on the
variable validation; if they bypassed Terraform, the `eu-regions-only` SCP
denies the API call itself.

**What I saw.** _TODO._

**Lesson.** One control is a convention; three independent ones are a guarantee you can show an auditor.

---

## 02 — Bad model reaches deployment

`bash drills/02-bad-model.sh`

**Break.** Train `v-bad` with 60% of drone/bird labels swapped (a bad labelling
batch) and skip the training gate, then deploy it.

**Expected.**
- Training logs show `test_accuracy` around 0.73 but `golden_accuracy` around 0.43.
  The holdout came from the same bad batch, so it looked acceptable; only the
  independent golden set exposed it.
- The new serving pod loads v-bad, `/readyz` returns 503, the pod never gets
  traffic. `maxUnavailable: 0` keeps both v1 pods serving; `predict.sh` still answers with v1.
- `ServingModelBelowQualityGate` fires, then `ServingRolloutStuck` after 3 minutes.

**What I saw.** _TODO._

**Fix.** `kubectl -n ml rollout undo deploy/uas-serve`. The model version is a
pod-template annotation, so undo restores the model as well as the pods.

**Lesson.** Evaluate on data the training pipeline never touches, and put the
gate where it cannot be skipped: in front of traffic.

---

## 03 — Spot interruption during training

`bash drills/03-spot-interruption.sh`

**Break.** Delete the training pod after round 3 of 8.

**Expected.** The Job creates a new pod; it logs `resuming from checkpoint: round 3`
and runs rounds 4–8 only. `TrainingPodRestarted` (info) fires.

**What I saw.** _TODO._

**Lesson.** Checkpoints are what make spot instances safe for training: here
spot is roughly 60–70% cheaper than on-demand (check current prices), and an
interruption costs one round.

---

## 04 — Data exfiltration attempt

`bash drills/04-exfiltration.sh`

**Break.** A pod with the training label runs Python that tries `example.com:443`.

**Expected.** DNS resolves, the connection times out. `object-store:9000` (the
one allowed path) connects.

**What I saw.** _TODO._

**Lesson.** In AWS the same attempt fails twice: the NetworkPolicy drops it,
and the subnet has no route to the internet in the first place.
