#!/usr/bin/env bash
# Run from a terminal connected to the target cluster. Never pass the runner token as an argument.
set +x
set -euo pipefail
umask 077

root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
out="$root/helm-values/forgejo/runner-auth.yaml"
for bin in kubectl kubeseal; do
  command -v "$bin" >/dev/null || { echo "Missing $bin" >&2; exit 1; }
done

context="$(kubectl config current-context)"
printf 'Cluster: %s\n' "$context"
read -r -p 'Forgejo runner UUID: ' uuid
uuid="${uuid%$'\r'}"
[[ "$uuid" =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]] || {
  echo 'Invalid runner UUID' >&2
  exit 1
}
read -r -s -p 'Forgejo runner token: ' token
token="${token%$'\r'}"
printf '\n'
[[ "$token" =~ ^[a-zA-Z0-9]{40}$ ]] || {
  echo 'Expected the 40-character runner token from Forgejo 15.' >&2
  exit 1
}

encrypted="$(printf '%s' "$token" | kubeseal --raw --scope strict \
  --context "$context" --controller-namespace infrastructure-dev \
  --controller-name sealed-secrets-controller \
  --namespace forgejo-runner --name forgejo-runner-auth)"
unset token
[[ "$encrypted" =~ ^[A-Za-z0-9+/]+=*$ && ${#encrypted} -gt 100 ]] || {
  echo 'kubeseal returned an unexpected result' >&2
  exit 1
}
tmp="$(mktemp "$out.XXXXXX")"
trap 'rm -f -- "$tmp"' EXIT
printf 'registration:\n  uuid: "%s"\n  encryptedToken: "%s"\n' "$uuid" "$encrypted" > "$tmp"
mv -- "$tmp" "$out"
echo 'Updated helm-values/forgejo/runner-auth.yaml'
