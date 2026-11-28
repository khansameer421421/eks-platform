#!/usr/bin/env bash
# One-time Vault initialisation after ArgoCD has deployed it.
#
# Vault auto-unseals with AWS KMS, so `operator init` returns *recovery* keys
# (used only for break-glass operations) and a root token. Both are written to
# AWS Secrets Manager — never to disk or your terminal scrollback.
#
# Then it configures:
#   - KV v2 at secret/
#   - Kubernetes auth so External Secrets Operator can log in with its SA token
#   - a read-only policy + role for ESO
#   - seed secrets for Grafana and the podinfo demo app
set -euo pipefail

CLUSTER="${CLUSTER_NAME:-platform-prod}"
NS=vault
v() { kubectl -n "$NS" exec -i vault-0 -- env VAULT_TOKEN="${VAULT_TOKEN:-}" vault "$@"; }

echo "Waiting for vault-0..."
kubectl -n "$NS" wait --for=jsonpath='{.status.phase}'=Running pod/vault-0 --timeout=300s

# `vault status` exits 2 while sealed/uninitialised, so don't let set -e abort.
STATUS="$(v status -format=json || true)"
if jq -e '.initialized == false' <<<"$STATUS" >/dev/null; then
  echo "Initialising Vault (KMS auto-unseal)..."
  INIT_JSON="$(v operator init -recovery-shares=5 -recovery-threshold=3 -format=json)"
  aws secretsmanager create-secret \
    --name "${CLUSTER}/vault/init" \
    --description "Vault recovery keys + initial root token for ${CLUSTER}" \
    --secret-string "$INIT_JSON" >/dev/null
  echo "Recovery keys + root token stored in Secrets Manager: ${CLUSTER}/vault/init"
fi

VAULT_TOKEN="$(aws secretsmanager get-secret-value --secret-id "${CLUSTER}/vault/init" \
  --query SecretString --output text | jq -r .root_token)"
export VAULT_TOKEN

echo "Waiting for raft peers to join..."
for i in {1..30}; do
  PEERS="$(v operator raft list-peers -format=json | jq '.data.config.servers | length')"
  [[ "$PEERS" -ge 3 ]] && break
  sleep 5
done
echo "Raft peers: $PEERS"

v secrets list -format=json | jq -e '."secret/"' >/dev/null || v secrets enable -path=secret kv-v2
v auth list -format=json | jq -e '."kubernetes/"' >/dev/null || v auth enable kubernetes

# Vault runs in-cluster, so it can use its own SA token + CA to verify callers.
v write auth/kubernetes/config kubernetes_host="https://kubernetes.default.svc:443"

v policy write external-secrets-read - <<'EOF'
path "secret/data/*"     { capabilities = ["read"] }
path "secret/metadata/*" { capabilities = ["read", "list"] }
EOF

v write auth/kubernetes/role/external-secrets \
  bound_service_account_names=external-secrets \
  bound_service_account_namespaces=external-secrets \
  policies=external-secrets-read \
  ttl=1h

# Seed secrets (idempotent: only if absent).
if ! v kv get secret/platform/grafana >/dev/null 2>&1; then
  v kv put secret/platform/grafana admin-user=admin admin-password="$(openssl rand -base64 24)"
fi
if ! v kv get secret/apps/podinfo >/dev/null 2>&1; then
  v kv put secret/apps/podinfo ui-message="Hello from Vault via External Secrets"
fi

# Enable a file audit device on the dedicated audit volume.
v audit list -format=json | jq -e '."file/"' >/dev/null || v audit enable file file_path=/vault/audit/audit.log

echo "Vault ready. ESO will sync secrets within its refresh interval."
