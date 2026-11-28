TF      := terraform -chdir=terraform
SCHEMA  := https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json
KCONF   := kubeconform -strict -summary -schema-location default -schema-location '$(SCHEMA)'

.PHONY: help state init plan apply kubeconfig vault-init validate lint destroy

help: ## Show targets
	@grep -E '^[a-z-]+:.*##' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*## "}{printf "  \033[36m%-12s\033[0m %s\n",$$1,$$2}'

state: ## One-time: create the S3 state bucket and backend.hcl
	./scripts/bootstrap-state.sh

init: ## terraform init with remote state
	$(TF) init -backend-config=backend.hcl

plan: ## terraform plan
	$(TF) plan -out=tfplan

apply: ## terraform apply the saved plan
	$(TF) apply tfplan

kubeconfig: ## Point kubectl at the cluster
	$$($(TF) output -raw configure_kubectl)

vault-init: ## One-time Vault init + ESO auth (after ArgoCD has synced Vault)
	CLUSTER_NAME=$$($(TF) output -raw cluster_name) ./scripts/vault-init.sh

validate: ## Offline checks: terraform validate + render and schema-check every manifest
	$(TF) init -backend=false -input=false >/dev/null
	$(TF) validate
	$(TF) fmt -check -recursive
	helm lint gitops/bootstrap gitops/platform-config/karpenter
	helm template x gitops/bootstrap | $(KCONF) -
	helm template x gitops/platform-config/karpenter | $(KCONF) -
	for d in gitops/platform-config/istio gitops/platform-config/vault gitops/platform-config/monitoring gitops/apps/*/; do \
	  kustomize build $$d | $(KCONF) - || exit 1; done

lint: ## tflint + checkov
	cd terraform && tflint --init && tflint
	checkov -d terraform --quiet --framework terraform

destroy: ## Tear down. Deletes ArgoCD apps first so LoadBalancers/EBS volumes are cleaned up.
	kubectl -n argocd delete application root --wait=true --timeout=10m || true
	kubectl delete nodepools --all --wait=true --timeout=10m || true
	$(TF) destroy
