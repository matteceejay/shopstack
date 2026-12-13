#!/usr/bin/env bash
# Fills the __PLACEHOLDERS__ in gitops/ with real values from Terraform, AWS and
# the Helm repos, and pins each chart to its current version.
# Run once from the repo root after `terraform apply` in infra/envs/dev.
# Safe to re-run: it only replaces placeholders that are still there
# (the ALB subnet CIDRs are re-read every time).
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

for bin in terraform aws helm yq jq gh; do
  command -v "$bin" >/dev/null || { echo "missing: $bin (brew install $bin)"; exit 1; }
done

TF_DIR=infra/envs/dev
tf_out() { terraform -chdir="$TF_DIR" output -raw "$1"; }

CLUSTER_NAME=$(tf_out cluster_name)
ECR_REGISTRY=$(tf_out ecr_registry)
ORDERS_QUEUE_URL=$(tf_out orders_queue_url)
VPC_ID=$(tf_out vpc_id)
AWS_REGION=${AWS_REGION:-us-east-1}

# Public repo -> https URL. Private repo -> SSH URL + read-only deploy key (see bootstrap script).
REPO_SLUG=$(gh repo view --json nameWithOwner -q .nameWithOwner)
VISIBILITY=$(gh repo view --json visibility -q .visibility)
if [[ "$VISIBILITY" == "PUBLIC" ]]; then
  REPO_URL="https://github.com/${REPO_SLUG}.git"
else
  REPO_URL="git@github.com:${REPO_SLUG}.git"
fi

echo "Looking up current chart versions..."
helm repo add eks https://aws.github.io/eks-charts >/dev/null 2>&1 || true
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update >/dev/null
latest() { helm search repo "$1" -o json | jq -r --arg n "$1" '.[] | select(.name==$n) | .version'; }

LBC_CHART=$(latest eks/aws-load-balancer-controller)
KPS_CHART=$(latest prometheus-community/kube-prometheus-stack)
ROLLOUTS_CHART=$(latest argo/argo-rollouts)
KYVERNO_CHART=${KYVERNO_CHART:-3.10.0} # the version validated in Phase 3

# Subnets the internet-facing ALB lives in (tagged kubernetes.io/role/elb=1 by Terraform)
ALB_CIDRS=$(aws ec2 describe-subnets --region "$AWS_REGION" \
  --filters "Name=vpc-id,Values=${VPC_ID}" "Name=tag:kubernetes.io/role/elb,Values=1" \
  --query 'sort(Subnets[].CidrBlock)' --output json)

cat <<EOF
  repo URL          $REPO_URL ($VISIBILITY)
  cluster           $CLUSTER_NAME
  ECR registry      $ECR_REGISTRY
  orders queue      $ORDERS_QUEUE_URL
  VPC               $VPC_ID
  ALB subnets       $(echo "$ALB_CIDRS" | jq -r 'join(", ")')
  LBC chart         $LBC_CHART
  Kyverno chart     $KYVERNO_CHART
  kube-prom chart   $KPS_CHART
  Rollouts chart    $ROLLOUTS_CHART
EOF

for v in LBC_CHART KPS_CHART ROLLOUTS_CHART; do
  [[ -n "${!v}" ]] || { echo "Could not resolve $v"; exit 1; }
done

# Replace placeholders in every YAML file under gitops/
files=$(grep -rl '__[A-Z_]*__' gitops --include='*.yaml' || true)
for f in $files; do
  sed -i.bak \
    -e "s|__GITHUB_REPO_URL__|${REPO_URL}|g" \
    -e "s|__CLUSTER_NAME__|${CLUSTER_NAME}|g" \
    -e "s|__AWS_REGION__|${AWS_REGION}|g" \
    -e "s|__VPC_ID__|${VPC_ID}|g" \
    -e "s|__ECR_REGISTRY__|${ECR_REGISTRY}|g" \
    -e "s|__ORDERS_QUEUE_URL__|${ORDERS_QUEUE_URL}|g" \
    -e "s|__LBC_CHART__|${LBC_CHART}|g" \
    -e "s|__KYVERNO_CHART__|${KYVERNO_CHART}|g" \
    -e "s|__KPS_CHART__|${KPS_CHART}|g" \
    -e "s|__ROLLOUTS_CHART__|${ROLLOUTS_CHART}|g" \
    "$f"
  rm -f "$f.bak"
done

# Values that change whenever the VPC is re-created (teardown -> apply):
# refreshed on every run, not just when a placeholder is still present.
VPC="$VPC_ID" yq -i '.vpcId = strenv(VPC)' gitops/platform/aws-load-balancer-controller/values.yaml
# Storefront network policy: only the ALB subnets may connect
CIDRS="$ALB_CIDRS" yq -i '.networkPolicy.allowFromCidrs = env(CIDRS)' gitops/services/storefront/values.yaml

left=$(grep -rn '__[A-Z_]*__' gitops --include='*.yaml' || true)
if [[ -n "$left" ]]; then
  echo "Placeholders still present:"; echo "$left"; exit 1
fi
echo "gitops/ configured. Next: scripts/set-image-refs.sh --from-ecr"
