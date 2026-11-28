################################################################################
# Vault — KMS key for auto-unseal + Pod Identity so the Vault pods can use it.
# Vault itself is deployed by ArgoCD (gitops/platform/vault.yaml) as a 3-node
# HA Raft cluster; no unseal keys are ever handled by humans.
################################################################################

resource "aws_kms_key" "vault_unseal" {
  description             = "${local.name} Vault auto-unseal"
  deletion_window_in_days = 30
  enable_key_rotation     = true
}

resource "aws_kms_alias" "vault_unseal" {
  name          = "alias/${local.name}-vault-unseal"
  target_key_id = aws_kms_key.vault_unseal.key_id
}

data "aws_iam_policy_document" "vault_unseal" {
  statement {
    sid       = "VaultAutoUnseal"
    actions   = ["kms:Encrypt", "kms:Decrypt", "kms:DescribeKey"]
    resources = [aws_kms_key.vault_unseal.arn]
  }
}

module "vault_pod_identity" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "~> 2.11"

  name = "${local.name}-vault"

  attach_custom_policy    = true
  source_policy_documents = [data.aws_iam_policy_document.vault_unseal.json]

  associations = {
    this = {
      cluster_name    = module.eks.cluster_name
      namespace       = "vault"
      service_account = "vault"
    }
  }
}
