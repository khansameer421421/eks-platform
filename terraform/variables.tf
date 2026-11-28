variable "name" {
  description = "Cluster / environment name. Used as a prefix for every resource."
  type        = string
  default     = "platform-prod"
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "us-east-1"
}

variable "kubernetes_version" {
  description = "EKS Kubernetes version."
  type        = string
  default     = "1.33"
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "single_nat_gateway" {
  description = "Use one NAT gateway (cheap, for dev) instead of one per AZ (HA, for prod)."
  type        = bool
  default     = false
}

variable "endpoint_public_access_cidrs" {
  description = "CIDRs allowed to reach the public EKS API endpoint. Lock this down to your office/VPN."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "system_node_instance_types" {
  description = "Instance types for the small managed node group that runs Karpenter, ArgoCD and CoreDNS."
  type        = list(string)
  default     = ["m7i.large", "m6i.large"]
}

variable "gitops_repo_url" {
  description = "Git repository ArgoCD watches (this repo)."
  type        = string
}

variable "gitops_revision" {
  description = "Branch, tag or commit ArgoCD tracks."
  type        = string
  default     = "main"
}

variable "argocd_chart_version" {
  description = "argo-cd Helm chart version."
  type        = string
  default     = "8.0.0"
}

variable "karpenter_chart_version" {
  description = "Karpenter Helm chart version."
  type        = string
  default     = "1.5.0"
}

variable "tags" {
  description = "Extra tags applied to every resource."
  type        = map(string)
  default     = {}
}
