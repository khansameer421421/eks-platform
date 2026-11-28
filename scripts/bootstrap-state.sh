#!/usr/bin/env bash
# One-time: create the encrypted, versioned S3 bucket for Terraform state
# and write terraform/backend.hcl. Native S3 locking — no DynamoDB table.
set -euo pipefail

REGION="${AWS_REGION:-us-east-1}"
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
BUCKET="${ACCOUNT_ID}-tfstate-eks-platform"

if ! aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null; then
  echo "Creating s3://$BUCKET in $REGION"
  if [[ "$REGION" == "us-east-1" ]]; then
    aws s3api create-bucket --bucket "$BUCKET" --region "$REGION"
  else
    aws s3api create-bucket --bucket "$BUCKET" --region "$REGION" \
      --create-bucket-configuration LocationConstraint="$REGION"
  fi
fi

aws s3api put-bucket-versioning --bucket "$BUCKET" --versioning-configuration Status=Enabled
aws s3api put-bucket-encryption --bucket "$BUCKET" --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"aws:kms"},"BucketKeyEnabled":true}]}'
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

cat > "$(dirname "$0")/../terraform/backend.hcl" <<EOF
bucket       = "$BUCKET"
key          = "eks-platform/prod/terraform.tfstate"
region       = "$REGION"
encrypt      = true
use_lockfile = true
EOF

echo "Wrote terraform/backend.hcl. Next: make init"
