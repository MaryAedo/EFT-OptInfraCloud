#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR/terraform"

: "${TF_STATE_BUCKET:?Configure TF_STATE_BUCKET con el bucket remoto de estado}"
aws sts get-caller-identity >/dev/null
terraform init -input=false \
  -backend-config="bucket=$TF_STATE_BUCKET" \
  -backend-config="key=techmarket/terraform.tfstate" \
  -backend-config="region=us-east-1" \
  -backend-config="encrypt=true"
terraform validate
terraform apply \
  -target=aws_key_pair.app \
  -target=aws_instance.linux \
  -target=aws_instance.windows \
  -target=aws_lb_target_group.app \
  -target=aws_lb.app \
  -target=aws_lb_listener.http \
  -target=aws_launch_template.app \
  -target=aws_autoscaling_group.app \
  -target=aws_autoscaling_policy.cpu
