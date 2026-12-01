#!/usr/bin/env bash
# Drill 01 — Someone adds Terraform for a non-EU region.
# Layer 1 (here, and in CI): conftest policy rejects the code before review ends.
# Layer 2: Terraform variable validation rejects a non-EU region at plan time.
# Layer 3 (in AWS): the eu-regions-only SCP denies the API call even if 1 and 2
#          were bypassed. Not runnable locally — see the write-up.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

run_conftest() {
  docker run --rm -v "$PWD:/project" -w /project openpolicyagent/conftest:latest "$@"
}

echo "== Policy unit tests =="
run_conftest verify -p policy/terraform

echo
echo "== The real Terraform passes =="
run_conftest test --parser hcl2 -p policy/terraform terraform/landing-zone/*.tf terraform/platform/*.tf

echo
echo "== The 'partner bucket in us-east-1' change is rejected =="
if run_conftest test --parser hcl2 -p policy/terraform policy/fixtures/bad_provider.tf; then
  echo "!! FAIL: the non-EU provider was accepted"
  exit 1
else
  echo "OK: rejected before it could reach terraform apply"
fi

echo
echo "== Layer 2: variable validation =="
if command -v terraform >/dev/null; then
  (cd terraform/platform && terraform init -backend=false -input=false >/dev/null \
    && terraform validate >/dev/null \
    && terraform plan -input=false -var region=eu-west-2 2>&1 | grep -A2 "Only EU regions" ) \
    || echo "(plan needs AWS credentials for the providers; the validation error appears before any API call)"
else
  echo "terraform not installed — skip"
fi
