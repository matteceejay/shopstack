#!/usr/bin/env bash
# Writes image tag + digest into gitops/services/<svc>/values.yaml.
#
#   CI (promote job):  scripts/set-image-refs.sh --from-dir image-refs
#        reads image-refs/<svc>.json files produced by the build job
#   First deploy:      scripts/set-image-refs.sh --from-ecr
#        uses the newest CI-built tag (12-char commit SHA) in each ECR repo
#
# Argo CD then deploys exactly that digest - the one Trivy scanned and Cosign signed.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"
SERVICES_DIR=gitops/services

set_ref() { # service tag digest
  local file="$SERVICES_DIR/$1/values.yaml"
  [[ -f "$file" ]] || { echo "skip $1: $file not found"; return; }
  [[ "$3" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "bad digest for $1: $3"; exit 1; }
  TAG="$2" DIGEST="$3" yq -i '.image.tag = strenv(TAG) | .image.digest = strenv(DIGEST)' "$file"
  echo "  $1 -> $2 @ ${3:0:19}..."
}

case "${1:-}" in
  --from-dir)
    dir=${2:?usage: --from-dir <dir>}
    shopt -s nullglob
    refs=("$dir"/*.json)
    (( ${#refs[@]} > 0 )) || { echo "no *.json in $dir"; exit 1; }
    for ref in "${refs[@]}"; do
      set_ref "$(jq -r .service "$ref")" "$(jq -r .tag "$ref")" "$(jq -r .digest "$ref")"
    done
    ;;
  --from-ecr)
    region=${AWS_REGION:-us-east-1}
    for svc_dir in "$SERVICES_DIR"/*/; do
      svc=$(basename "$svc_dir")
      # Newest image that has a commit-SHA tag (ignores cosign sha256-* tags)
      read -r tag digest < <(aws ecr describe-images --region "$region" \
        --repository-name "shopstack/$svc" --output json \
        | jq -r '[.imageDetails[]
                   | select(.imageTags != null)
                   | {t: (.imageTags[] | select(test("^[0-9a-f]{12}$"))), d: .imageDigest, p: .imagePushedAt}]
                 | sort_by(.p) | last | "\(.t) \(.d)"')
      [[ -n "${tag:-}" && "$tag" != "null" ]] || { echo "no CI image in shopstack/$svc"; exit 1; }
      set_ref "$svc" "$tag" "$digest"
    done
    ;;
  *)
    echo "usage: $0 --from-dir <dir> | --from-ecr"; exit 2 ;;
esac
