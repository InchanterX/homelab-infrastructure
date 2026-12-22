#!/usr/bin/env bash
# Run with Bash, kubectl, kubeseal and access to the target cluster.
# Plaintext is passed through stdin; only encrypted data is written to disk.
set +x
set -euo pipefail
umask 077

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/kustomization/external-gitlab-runner/base"
NAMESPACE=external-gitlab-runner
NAME=external-gitlab-runner-auth
CONTROLLER_NAME="${CONTROLLER_NAME:-sealed-secrets-controller}"
CONTROLLER_NAMESPACE="${CONTROLLER_NAMESPACE:-infrastructure-dev}"
for bin in kubectl kubeseal; do
  command -v "$bin" >/dev/null || { echo "Missing $bin" >&2; exit 1; }
done
exec 3<>/dev/tty
printf 'Cluster: %s; namespace: %s\n' "$(kubectl config current-context)" "$NAMESPACE" >&3
STAGE="$(mktemp -d "$OUT/.staging.XXXXXX")"
trap 'rm -rf -- "$STAGE"' EXIT
kubeseal --fetch-cert --controller-name "$CONTROLLER_NAME" \
  --controller-namespace "$CONTROLLER_NAMESPACE" > "$STAGE/cert.pem"
while true; do
  IFS= read -r -s -p 'Runner authentication token (glrt-...): ' TOKEN <&3
  printf '\n' >&3
  [[ "$TOKEN" == glrt-?* ]] || { echo 'Expected a glrt- authentication token.' >&3; continue; }
  IFS= read -r -s -p 'Repeat token: ' CONFIRM <&3
  printf '\n' >&3
  [[ "$TOKEN" == "$CONFIRM" ]] && break
  echo 'Tokens do not match.' >&3
done
seal() {
  kubeseal --raw --scope strict --cert "$STAGE/cert.pem" \
    --namespace "$NAMESPACE" --name "$NAME"
}
ENCRYPTED_TOKEN="$(printf '%s' "$TOKEN" | seal)"
unset TOKEN CONFIRM
ENCRYPTED_EMPTY="$(printf '' | seal)"
cat > "$STAGE/$NAME.yaml" <<EOF
apiVersion: bitnami.com/v1alpha1
kind: SealedSecret
metadata:
  name: $NAME
  namespace: $NAMESPACE
  annotations:
    argocd.argoproj.io/sync-wave: "-1"
spec:
  template:
    metadata:
      name: $NAME
      namespace: $NAMESPACE
    type: Opaque
  encryptedData:
    runner-token: $ENCRYPTED_TOKEN
    runner-registration-token: $ENCRYPTED_EMPTY
EOF
cat > "$STAGE/kustomization.yaml" <<EOF
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - $NAME.yaml
EOF
mv -- "$STAGE/$NAME.yaml" "$OUT/$NAME.yaml"
mv -- "$STAGE/kustomization.yaml" "$OUT/kustomization.yaml"
echo "SealedSecret written to $OUT. Review and commit the changes. No resources were applied." >&3
