################################################################################
# Karpenter — IAM, SQS interruption queue, EventBridge rules, Pod Identity.
# The controller is installed here (it must exist before any app nodes can
# launch); NodePools / EC2NodeClasses are managed by ArgoCD from
# gitops/platform-config/karpenter.
################################################################################

module "karpenter" {
  source  = "terraform-aws-modules/eks/aws//modules/karpenter"
  version = "~> 21.30"

  cluster_name = module.eks.cluster_name

  # Name the node role predictably so EC2NodeClass in Git can reference it.
  node_iam_role_use_name_prefix   = false
  node_iam_role_name              = "${local.name}-karpenter-node"
  create_pod_identity_association = true

  node_iam_role_additional_policies = {
    AmazonSSMManagedInstanceCore = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
  }
}

resource "helm_release" "karpenter" {
  name             = "karpenter"
  namespace        = "kube-system"
  repository       = "oci://public.ecr.aws/karpenter"
  chart            = "karpenter"
  version          = var.karpenter_chart_version
  create_namespace = false
  wait             = true

  values = [yamlencode({
    replicas = 2
    nodeSelector = {
      "karpenter.sh/controller" = "true"
    }
    tolerations = [{
      key      = "CriticalAddonsOnly"
      operator = "Exists"
    }]
    dnsPolicy = "Default"
    settings = {
      clusterName       = module.eks.cluster_name
      clusterEndpoint   = module.eks.cluster_endpoint
      interruptionQueue = module.karpenter.queue_name
    }
    serviceMonitor = {
      enabled = false # turned on by ArgoCD once the Prometheus CRDs exist
    }
    webhook = {
      enabled = false
    }
  })]
}
