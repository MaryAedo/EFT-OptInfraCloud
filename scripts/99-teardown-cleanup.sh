#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR/terraform"

echo "Se eliminarán los recursos administrados por este estado de Terraform."
read -r -p "Escriba 'destroy' para confirmar: " confirmation
[[ "$confirmation" == "destroy" ]] || { echo "Cancelado."; exit 1; }

: "${TF_STATE_BUCKET:?Configure TF_STATE_BUCKET con el bucket remoto de estado}"
aws sts get-caller-identity >/dev/null
terraform init -input=false \
  -backend-config="bucket=$TF_STATE_BUCKET" \
  -backend-config="key=techmarket/terraform.tfstate" \
  -backend-config="region=us-east-1" \
  -backend-config="encrypt=true"
terraform destroy -auto-approve
