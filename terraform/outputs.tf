output "cluster_name" {
  value = module.eks.cluster_name
}

output "cluster_endpoint" {
  value = module.eks.cluster_endpoint
}

output "region" {
  value = var.region
}

output "configure_kubectl" {
  description = "Run this to point kubectl at the new cluster."
  value       = "aws eks update-kubeconfig --region ${var.region} --name ${module.eks.cluster_name}"
}

output "karpenter_node_role" {
  value = module.karpenter.node_iam_role_name
}

output "karpenter_interruption_queue" {
  value = module.karpenter.queue_name
}

output "vault_kms_key_id" {
  value = aws_kms_key.vault_unseal.key_id
}

output "vpc_id" {
  value = module.vpc.vpc_id
}
