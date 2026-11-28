#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR/terraform"

: "${TF_VAR_db_password:?Configure TF_VAR_db_password en el entorno de forma segura}"
: "${TF_STATE_BUCKET:?Configure TF_STATE_BUCKET con el bucket remoto de estado}"
aws sts get-caller-identity >/dev/null
terraform init -input=false \
  -backend-config="bucket=$TF_STATE_BUCKET" \
  -backend-config="key=techmarket/terraform.tfstate" \
  -backend-config="region=us-east-1" \
  -backend-config="encrypt=true"
terraform validate
terraform apply \
  -target=aws_ebs_volume.data \
  -target=aws_ebs_snapshot.data \
  -target=aws_efs_file_system.shared \
  -target=aws_efs_mount_target.private \
  -target=aws_s3_bucket.assets \
  -target=aws_s3_bucket_versioning.assets \
  -target=aws_s3_bucket_lifecycle_configuration.assets \
  -target=aws_db_subnet_group.mysql \
  -target=aws_db_instance.mysql
