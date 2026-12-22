#!/usr/bin/env bash
set -euo pipefail
umask 077
cert="${1:?Usage: bash scripts/external-gitlab-runner-ca.sh /path/to/innoca-ca.pem}"
root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
dir="$root/kustomization/external-gitlab-runner/base"
values="$root/helm-values/external-gitlab-runner/values.yaml"
name=external-gitlab-ca
host=kubsec-gitlab.innoca.local
if ! grep -q 'vpn.yaml' "$dir/kustomization.yaml" || grep -q '127.0.0.1' "$values"; then
  echo 'Use the checkout containing the deployed VPN and Service IP.' >&2
  exit 1
fi
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
# Extract certificates only. Never copy key material into the repository.
openssl crl2pkcs7 -nocrl -certfile "$cert" | openssl pkcs7 -print_certs |
  sed -n '/^-----BEGIN CERTIFICATE-----$/,/^-----END CERTIFICATE-----$/p' > "$stage/ca.pem"
openssl x509 -in "$stage/ca.pem" -noout -subject -issuer -checkend 0
openssl x509 -in "$stage/ca.pem" -noout -ext basicConstraints | grep -q 'CA:TRUE' ||
  { echo 'Expected a CA certificate, not the GitLab server certificate.' >&2; exit 1; }
kubectl config current-context
kubectl create secret generic "$name" -n external-gitlab-runner \
  --from-file="$host.crt=$stage/ca.pem" --dry-run=client -o json |
  kubeseal --format yaml --scope strict \
    --controller-name "${CONTROLLER_NAME:-sealed-secrets-controller}" \
    --controller-namespace "${CONTROLLER_NAMESPACE:-infrastructure-dev}" > "$stage/ca.yaml"
mv "$stage/ca.yaml" "$dir/gitlab-ca.yaml"
if ! grep -q 'gitlab-ca.yaml' "$dir/kustomization.yaml"; then
  sed -i '/^resources:$/a\  - gitlab-ca.yaml' "$dir/kustomization.yaml"
fi
if ! grep -q '^certsSecretName:' "$values"; then
  printf '\ncertsSecretName: %s\n' "$name" >> "$values"
fi
grep -Fxq "certsSecretName: $name" "$values"
kubectl kustomize "$dir" > /dev/null
echo 'Review gitlab-ca.yaml, kustomization.yaml and values.yaml before committing.'
