# Runbook

## ArgoCD app stuck `OutOfSync` / `Degraded`

```bash
kubectl -n argocd get applications
kubectl -n argocd describe application <name>        # look at .status.conditions
argocd app diff <name>                                # if the CLI is installed
```

Common causes:
- **CRD not there yet** — the app is in an earlier wave than the chart providing its CRDs. ArgoCD retries
  with backoff; it resolves itself once the CRD owner syncs.
- **Webhook timeouts on istiod** — the control plane can't reach port 15017 on nodes. Check the
  `istio_webhook` rule in `terraform/main.tf` exists on the node security group.

## Pods pending, no new nodes

```bash
kubectl -n kube-system logs deploy/karpenter -c controller | grep -i -E "error|could not"
kubectl get nodepools,nodeclaims
```

- `exceeded limits` → raise `limits` in `gitops/platform-config/karpenter/values.yaml`.
- `no subnets found` → the private subnets are missing the `karpenter.sh/discovery` tag.
- Spot `InsufficientInstanceCapacity` → normal; the `on-demand` pool takes over.

## Vault sealed

Auto-unseal uses KMS. If a pod is sealed:

```bash
kubectl -n vault logs vault-0 | grep -i kms
aws kms describe-key --key-id alias/<cluster>-vault-unseal
```

Usually the Pod Identity association is missing or the KMS key is pending deletion.

## Secret not appearing in an app namespace

```bash
kubectl -n <ns> describe externalsecret <name>
kubectl get clustersecretstore vault -o yaml   # .status.conditions
```

`permission denied` → the Vault path isn't covered by the `external-secrets-read` policy, or the
secret doesn't exist (`vault kv get secret/<path>`).

## Rotate the Grafana password

```bash
kubectl -n vault exec -it vault-0 -- vault kv put secret/platform/grafana admin-user=admin admin-password=<new>
kubectl -n monitoring annotate externalsecret grafana-admin force-sync=$(date +%s) --overwrite
kubectl -n monitoring rollout restart deploy kube-prometheus-stack-grafana
```

## Upgrade Kubernetes

1. Bump `kubernetes_version` in `terraform.tfvars`, `make plan apply` (control plane + managed node group).
2. Karpenter nodes use `al2023@latest`, so they pick up the matching AMI on their next replacement.
   To force it now: `kubectl delete nodeclaims --all` (PDBs keep apps available).
