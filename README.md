# Production EKS Platform

**Terraform · Amazon EKS · Karpenter · ArgoCD (GitOps) · Istio · Prometheus/Grafana · HashiCorp Vault**

A production-shaped Kubernetes platform on AWS. You run `terraform apply` once and get a cluster that
**manages itself from Git**, scales its own nodes on Spot, encrypts all service-to-service traffic, keeps
secrets out of Git, and ships SLO alerts from day one.

The platform is the product. Application teams add a folder under `gitops/apps/` and get autoscaling,
mTLS, zero-trust authorization, Vault-backed secrets, dashboards, and burn-rate alerts without asking anyone.

[![ci](../../actions/workflows/ci.yml/badge.svg)](../../actions/workflows/ci.yml)

---

## Architecture

```mermaid
flowchart TB
    dev([Engineer]) -->|git push| gh[(GitHub repo<br/>gitops/)]
    dev -->|terraform apply<br/>once| tf[Terraform]

    subgraph aws[AWS account]
        direction TB
        tf -->|creates| vpc
        subgraph vpc[VPC · 3 AZs]
            direction TB
            nlb[Network Load Balancer<br/>public subnets]

            subgraph eks[EKS control plane · KMS-encrypted secrets · audit logs]
            end

            subgraph sys[Managed node group · system · tainted CriticalAddonsOnly]
                argocd[ArgoCD]
                karp[Karpenter]
                istiod[istiod]
                lbc[AWS LB Controller]
            end

            subgraph kn[Karpenter nodes · Spot first, On-Demand fallback · private subnets]
                igw[Istio ingress gateway]
                app[podinfo + Envoy sidecars]
                prom[Prometheus · Alertmanager · Grafana]
                vault[Vault HA · 3× Raft]
                eso[External Secrets Operator]
            end
        end

        kms[(KMS<br/>Vault auto-unseal)]
        sqs[(SQS<br/>Spot interruption queue)]
        ec2[(EC2 Fleet)]
    end

    users([Users]) --> nlb --> igw -->|mTLS| app
    gh -->|pull + reconcile| argocd
    argocd -->|syncs everything below| kn
    karp -->|launch / consolidate| ec2
    sqs -->|interruption events| karp
    vault -->|unseal| kms
    eso -->|k8s auth| vault
    eso -->|Secret| app
    prom -->|scrape| app
    prom -->|scrape| istiod
```

### How a change flows

```mermaid
sequenceDiagram
    participant E as Engineer
    participant G as GitHub
    participant CI as GitHub Actions
    participant A as ArgoCD
    participant K as Kubernetes
    participant KP as Karpenter
    E->>G: PR changes gitops/apps/podinfo
    G->>CI: terraform validate · helm lint · kubeconform · checkov
    CI-->>G: ✅ checks pass
    E->>G: merge to main
    A->>G: poll / webhook
    A->>K: apply diff (prune + self-heal)
    K->>KP: pending pods
    KP->>K: new Spot node in ~45s
    Note over K: Istio injects sidecar, ESO pulls secret from Vault,<br/>Prometheus starts scraping, SLO rules go live
```

---

## What's in the box

| Layer | Tool | Production decisions |
|---|---|---|
| Network | `terraform-aws-modules/vpc` | 3 AZs; NAT per AZ (toggle for dev); separate *intra* subnets for control-plane ENIs; VPC flow logs |
| Cluster | `terraform-aws-modules/eks` v21 | Secrets envelope-encrypted with KMS; API/audit/authenticator logs; access entries (no `aws-auth` ConfigMap); EKS Pod Identity everywhere (no static keys, no IRSA OIDC sprawl); VPC CNI prefix delegation (~110 pods/node) |
| Compute | Karpenter v1 | Tiny tainted managed node group for controllers only. All workloads on Karpenter: Spot (weight 100) → On-Demand fallback (weight 10), amd64 + arm64, c/m/r gen 6+; consolidation; 30-day node expiry; disruption budgets that freeze consolidation during business hours; SQS interruption handling; CPU/memory limits as a cost guardrail; IMDSv2 hop-limit 1 |
| GitOps | ArgoCD + app-of-apps | Terraform installs **only** Karpenter and ArgoCD. Everything else is a Helm-rendered Application with sync waves. Terraform outputs (role names, KMS key id) are injected as Helm values, so there are no hard-coded ARNs in Git. An ApplicationSet turns every `gitops/apps/*` folder into an app |
| Mesh | Istio 1.26 | Istio CNI (no privileged init containers → Pod Security *baseline* is enforceable); mesh-wide **STRICT mTLS**; `REGISTRY_ONLY` egress; error-only access logs; per-app AuthorizationPolicy; retries, timeouts, outlier detection |
| Ingress | AWS LB Controller + Istio gateway | NLB in IP-target mode, cross-zone, straight to gateway pods |
| Observability | kube-prometheus-stack | HA Prometheus + Alertmanager on gp3; cluster-wide ServiceMonitor/PodMonitor discovery; Envoy + istiod scraping; Istio Grafana dashboards provisioned; alerts for Karpenter limits, EC2 API errors, mesh 5xx, sealed Vault |
| SLOs | PrometheusRule | 99.9% availability SLO with Google SRE multi-window burn-rate alerts + p99 latency alert on the sample app |
| Secrets | Vault HA + External Secrets | 3-node Raft spread across AZs; **AWS KMS auto-unseal** (no human ever holds unseal keys); recovery keys go straight to Secrets Manager; ESO uses Vault Kubernetes auth; Grafana admin and app secrets come from Vault, never Git |
| Storage | EBS CSI | `gp3` encrypted default StorageClass, `WaitForFirstConsumer` |
| Supply chain | GitHub Actions + Renovate | fmt/validate/tflint, Checkov, Helm lint, strict kubeconform against CRD schemas; Renovate bumps Terraform modules and every pinned Helm chart (Istio grouped) |

---

## Repository layout

```
terraform/                     # Day-0 infra. Applied once, rarely changed.
  main.tf                      #   VPC, EKS, add-ons, Pod Identity roles, gp3 StorageClass
  karpenter.tf                 #   Karpenter IAM/SQS + controller Helm release
  vault.tf                     #   KMS unseal key + Vault Pod Identity
  argocd.tf                    #   ArgoCD + root app-of-apps (hands TF outputs to Git)
gitops/
  bootstrap/                   # App-of-apps Helm chart: one Application per platform component
    values.yaml                #   ← every platform chart + version + values, in one file
  platform-config/
    karpenter/                 #   EC2NodeClass + Spot / On-Demand NodePools
    istio/                     #   STRICT mTLS, Telemetry, shared Gateway, monitors
    vault/                     #   ClusterSecretStore (ESO → Vault)
    monitoring/                #   Grafana admin ExternalSecret, platform alerts
  apps/
    podinfo/                   # Reference workload using every platform feature
scripts/                       # state bucket bootstrap, Vault init, repo rename
.github/workflows/ci.yml       # Validation pipeline
```

---

## Deploy it

**Prerequisites:** AWS CLI (admin creds), Terraform ≥ 1.10, kubectl, helm, jq.

```bash
# 0. Fork this repo, then point the manifests at your fork
./scripts/set-repo.sh <your-github-user>
git commit -am "chore: point gitops at my fork" && git push

# 1. Remote state (S3 + native locking)
make state

# 2. Configure
cp terraform/terraform.tfvars.example terraform/terraform.tfvars   # edit repo URL + your IP

# 3. Build the cluster (~20 min)
make init plan apply
make kubeconfig

# 4. Watch ArgoCD bring up the platform
kubectl -n argocd get applications -w

# 5. Initialise Vault once (KMS auto-unseal; keys go to Secrets Manager)
make vault-init

# 6. Hit the sample app through the mesh
curl http://$(kubectl -n istio-ingress get svc istio-ingressgateway -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
```

Grafana:

```bash
kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80
# user/password: vault kv get secret/platform/grafana
```

Tear down (deletes Argo apps first so NLBs and EBS volumes don't leak):

```bash
make destroy
```

## Validate without an AWS account

Everything is checked offline in CI, and you can run the same thing locally:

```bash
make validate
```

This runs `terraform validate` against the real registry modules, lints both Helm charts, renders every
Application and manifest, and validates all of them (including Karpenter, Istio, ESO and Prometheus CRDs)
with strict `kubeconform`.

---

## Design decisions

<details><summary><b>Why does Terraform install Karpenter and ArgoCD, but nothing else?</b></summary>

Karpenter has to exist before any workload nodes can launch, and ArgoCD has to exist before GitOps can
start. Everything else belongs to Git so it is reviewed in PRs, drift-corrected by `selfHeal`, and
upgraded by Renovate. Terraform state stays small and rarely changes.
</details>

<details><summary><b>How do Terraform outputs reach Git-managed apps without hard-coding ARNs?</b></summary>

`terraform/argocd.tf` creates the root Application with `helm.valuesObject` containing cluster name,
region, VPC id, Karpenter node role and the Vault KMS key id. The bootstrap chart passes each app's
`values` through `tpl`, so `"{{ .Values.cluster.vaultKmsKeyId }}"` in Git resolves at render time.
</details>

<details><summary><b>Why EKS Pod Identity instead of IRSA?</b></summary>

No OIDC provider trust policies to maintain per role, role reuse across clusters, and the association
lives with the cluster. Karpenter, EBS CSI, the AWS LB Controller and Vault all use it.
</details>

<details><summary><b>Why Istio CNI?</b></summary>

Without it every meshed pod gets an `istio-init` container with `NET_ADMIN`/`NET_RAW`, which violates
Pod Security *baseline*. The CNI DaemonSet does the iptables setup on the node instead.
</details>

<details><summary><b>Why Vault plus External Secrets, not the Vault Agent injector?</b></summary>

ESO produces normal Kubernetes Secrets, so apps need no Vault awareness and no sidecar. One component
(ESO) authenticates to Vault with one narrowly-scoped read-only role.
</details>

<details><summary><b>Spot safety</b></summary>

Spot is preferred by weight, but every pod is spread across zones (`topologySpreadConstraints`) and
protected by a PDB; Karpenter receives the 2-minute interruption notice via SQS and drains early;
On-Demand is the fallback pool when Spot capacity is unavailable.
</details>

---

## Cost (us-east-1, rough)

| Item | ~$/month |
|---|---|
| EKS control plane | 73 |
| 2 × m7i.large system nodes | 145 |
| 3 × NAT gateways (set `single_nat_gateway = true` for dev: −$65 each) | 100 |
| Workload nodes (Spot, scales to demand) | varies |
| NLB, EBS, KMS, CloudWatch logs | ~30 |

**Run it for an afternoon, take screenshots, `make destroy`.** A few hours costs a couple of dollars.

---

## Roadmap

- cert-manager + Let's Encrypt for HTTPS on the gateway, and TLS on the Vault listener
- Argo Rollouts canary deploys driven by the Istio success-rate metric
- Kyverno policies (signed images, required resource requests)
- Multi-cluster: one ArgoCD managing `dev` and `prod` via ApplicationSet cluster generator
- Loki + Tempo for logs and traces next to Prometheus

## License

MIT
