################################################################################
# ArgoCD — the only workload Terraform installs besides Karpenter.
# After this, the cluster manages itself from Git (app-of-apps).
################################################################################

resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version
  create_namespace = true
  wait             = true

  values = [yamlencode({
    global = {
      nodeSelector = { "node-role/system" = "true" }
      tolerations  = [{ key = "CriticalAddonsOnly", operator = "Exists" }]
    }
    configs = {
      params = {
        "server.insecure" = true # TLS terminates at the Istio ingress gateway
      }
      cm = {
        # Track resources by annotation, not label — avoids clashes with Helm-managed labels.
        "application.resourceTrackingMethod" = "annotation"
      }
    }
    controller     = { replicas = 1 }
    server         = { replicas = 2 }
    repoServer     = { replicas = 2 }
    applicationSet = { replicas = 2 }
    redis-ha       = { enabled = false }
  })]

  depends_on = [helm_release.karpenter]
}

# Root "app of apps". Values that only Terraform knows (role names, queue
# names, KMS key ids) are handed to Git-managed apps via Helm parameters.
resource "helm_release" "argocd_root" {
  name       = "argocd-root"
  namespace  = "argocd"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = "2.0.2"

  values = [yamlencode({
    applications = {
      root = {
        namespace  = "argocd"
        project    = "default"
        finalizers = ["resources-finalizer.argocd.argoproj.io"]
        source = {
          repoURL        = var.gitops_repo_url
          targetRevision = var.gitops_revision
          path           = "gitops/bootstrap"
          helm = {
            valuesObject = {
              repoURL        = var.gitops_repo_url
              targetRevision = var.gitops_revision
              cluster = {
                name              = module.eks.cluster_name
                region            = var.region
                vpcId             = module.vpc.vpc_id
                karpenterNodeRole = module.karpenter.node_iam_role_name
                vaultKmsKeyId     = aws_kms_key.vault_unseal.key_id
              }
            }
          }
        }
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = "argocd"
        }
        syncPolicy = {
          automated = { prune = true, selfHeal = true }
        }
      }
    }
  })]

  depends_on = [helm_release.argocd]
}
