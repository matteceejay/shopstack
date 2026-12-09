#!/usr/bin/env bash
# One-time hand-off to GitOps: installs Argo CD, creates the secrets that must
# never live in Git, and applies the root Application. After this, every change
# to the cluster is a commit.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

ARGOCD_CHART=${ARGOCD_CHART:-}   # empty = latest argo/argo-cd chart
REPO_SLUG=$(gh repo view --json nameWithOwner -q .nameWithOwner)
VISIBILITY=$(gh repo view --json visibility -q .visibility)

if grep -rq '__[A-Z_]*__' gitops --include='*.yaml'; then
  echo "Run scripts/configure-gitops.sh first (placeholders remain)"; exit 1
fi
if git status --porcelain gitops | grep -q .; then
  echo "Commit and push gitops/ first - Argo CD deploys what is on main, not local files"; exit 1
fi

kubectl cluster-info >/dev/null

# ---- 1. Kyverno: hand the Phase 3 Helm-CLI release over to Argo CD
if helm status kyverno -n kyverno >/dev/null 2>&1; then
  echo "Removing CLI-installed Kyverno (Argo CD reinstalls it from Git in a minute)..."
  helm uninstall kyverno -n kyverno --wait
fi

# ---- 2. Argo CD
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update argo >/dev/null
helm upgrade --install argocd argo/argo-cd \
  --namespace argocd --create-namespace \
  ${ARGOCD_CHART:+--version "$ARGOCD_CHART"} \
  -f gitops/bootstrap/argocd-values.yaml \
  --wait --timeout 10m

# ---- 3. Private repo only: read-only deploy key so Argo CD can clone over SSH
if [[ "$VISIBILITY" != "PUBLIC" ]]; then
  if ! kubectl -n argocd get secret repo-shopstack >/dev/null 2>&1; then
    keydir=$(mktemp -d); trap 'rm -rf "$keydir"' EXIT
    ssh-keygen -t ed25519 -N "" -C "argocd-shopstack" -f "$keydir/key" -q
    gh repo deploy-key add "$keydir/key.pub" --title "argocd-shopstack-dev" # read-only by default
    kubectl -n argocd create secret generic repo-shopstack \
      --from-literal=type=git \
      --from-literal=url="git@github.com:${REPO_SLUG}.git" \
      --from-file=sshPrivateKey="$keydir/key"
    kubectl -n argocd label secret repo-shopstack argocd.argoproj.io/secret-type=repository
  fi
fi

# ---- 4. Database password (generated here, stored only in the cluster; Phase 5 -> Secrets Manager)
for ns in data shop; do kubectl get ns "$ns" >/dev/null 2>&1 || kubectl create ns "$ns"; done
if ! kubectl -n data get secret postgres-credentials >/dev/null 2>&1; then
  PGPASS=$(openssl rand -hex 24)
  kubectl -n data create secret generic postgres-credentials --from-literal=password="$PGPASS"
  kubectl -n shop create secret generic orders-db \
    --from-literal=url="postgresql://shop:${PGPASS}@postgres.data.svc.cluster.local:5432/shop"
  unset PGPASS
fi

# ---- 5. Hand over to Git
kubectl apply -f gitops/bootstrap/root-app.yaml

cat <<'EOF'

Argo CD is installed and watching gitops/apps on main.
  UI:       kubectl -n argocd port-forward svc/argocd-server 8081:80   ->  http://localhost:8081
  user:     admin
  password: kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
  watch:    kubectl -n argocd get applications -w
EOF
