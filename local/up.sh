#!/usr/bin/env bash
# Builds the whole ML platform on a local kind cluster (free, ~10-15 minutes),
# trains model v1 and deploys it.
set -euo pipefail

cd "$(dirname "$0")/.."
CLUSTER=uas
IMAGE=ghcr.io/arun-singh-chauhan-09/omnisent-sovereign-ml-platform:0.1.0

for tool in docker kind kubectl helm envsubst python3; do
  command -v "$tool" >/dev/null || { echo "missing: $tool"; exit 1; }
done
step() { printf '\n==> %s\n' "$*"; }

step "kind cluster"
kind get clusters | grep -qx "$CLUSTER" || kind create cluster --config local/kind-config.yaml
kubectl config use-context "kind-$CLUSTER" >/dev/null

step "build the ML image and load it into kind"
docker build -t "$IMAGE" ml/
kind load docker-image "$IMAGE" --name "$CLUSTER"

step "monitoring: Prometheus, Alertmanager, Grafana, Loki, Alloy"
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null
helm repo add grafana https://grafana.github.io/helm-charts >/dev/null
helm repo update >/dev/null
helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack \
  -n monitoring --create-namespace -f observability/values-kube-prometheus-stack.yaml --wait --timeout 10m
helm upgrade --install loki grafana/loki -n monitoring -f observability/values-loki.yaml --wait --timeout 10m
helm upgrade --install alloy grafana/alloy -n monitoring -f observability/values-alloy.yaml --wait
kubectl apply -f observability/alerts.yaml
kubectl -n monitoring create configmap uas-dashboards --from-file=observability/dashboards/ \
  --dry-run=client -o yaml | kubectl label --local -f - grafana_dashboard=1 -o yaml | kubectl apply -f -

step "Argo CD (keeps k8s/overlays/local in sync with GitHub)"
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n argocd --server-side --force-conflicts \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl -n argocd rollout status deploy/argocd-repo-server --timeout=5m

step "object-store credentials (random, never in Git)"
kubectl create namespace ml --dry-run=client -o yaml | kubectl apply -f -
kubectl label namespace ml --overwrite pod-security.kubernetes.io/enforce=restricted >/dev/null
if ! kubectl -n ml get secret object-store-credentials >/dev/null 2>&1; then
  kubectl -n ml create secret generic object-store-credentials \
    --from-literal=AWS_ACCESS_KEY_ID="uas-$(openssl rand -hex 4)" \
    --from-literal=AWS_SECRET_ACCESS_KEY="$(openssl rand -hex 24)"
fi

step "platform via GitOps"
kubectl apply -f argocd/ml-platform.yaml
until kubectl -n ml get deploy object-store mlflow >/dev/null 2>&1; do sleep 5; done
kubectl -n ml rollout status deploy/object-store --timeout=5m
kubectl -n ml rollout status deploy/mlflow --timeout=5m

step "create the models bucket"
bash local/s3.sh mb s3://models || true

step "train and publish model v1"
bash local/train.sh v1

step "serving v1"
kubectl -n ml rollout restart deploy/uas-serve
kubectl -n ml rollout status deploy/uas-serve --timeout=5m

step "done"
cat <<'EOF'
Open the UIs:   bash local/ui.sh
Try a request:  bash local/predict.sh
Run the drills: drills/README.md
Tear down:      bash local/down.sh
EOF
