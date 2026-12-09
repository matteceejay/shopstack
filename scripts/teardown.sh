#!/usr/bin/env bash
# Destroys the dev environment in the right order. The ALB and EBS volumes are
# created by controllers inside the cluster, not by Terraform, so they must be
# removed first - otherwise `terraform destroy` hangs on the VPC and you keep
# paying for an orphaned load balancer.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
AWS_REGION=${AWS_REGION:-us-east-1}

read -r -p "Destroy the shopstack dev cluster? Type 'destroy' to continue: " answer
[[ "$answer" == "destroy" ]] || { echo "cancelled"; exit 1; }

if kubectl cluster-info >/dev/null 2>&1; then
  echo "1/4 Pause Argo CD so it doesn't recreate what we delete"
  kubectl -n argocd scale statefulset argocd-application-controller --replicas=0 2>/dev/null || true

  echo "2/4 Delete Ingresses (ALBs) and wait for the controller to clean up"
  kubectl delete ingress --all -A --wait=true --timeout=5m || true

  echo "3/4 Delete PVCs (EBS volumes)"
  kubectl delete statefulset --all -n data --wait=true --timeout=3m || true
  kubectl delete pvc --all -A --wait=true --timeout=5m || true
fi

VPC_ID=$(terraform -chdir=infra/envs/dev output -raw vpc_id 2>/dev/null || true)
if [[ -n "$VPC_ID" ]]; then
  for _ in $(seq 1 30); do
    n=$(aws elbv2 describe-load-balancers --region "$AWS_REGION" \
      --query "length(LoadBalancers[?VpcId=='${VPC_ID}'])" --output text)
    [[ "$n" == "0" ]] && break
    echo "   waiting for $n load balancer(s) to go..."; sleep 10
  done
fi

echo "4/4 terraform destroy"
terraform -chdir=infra/envs/dev destroy
