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
PROFILE="${1:?Usage: bash scripts/external-gitlab-runner-secrets.sh /path/to/client.ovpn}"
[[ -s "$PROFILE" ]] || { echo 'Missing VPN profile' >&2; exit 1; }
printf 'Cluster: %s; namespace: %s\n' "$(kubectl config current-context)" "$NAMESPACE" >&3
# Preserve an existing allocation or the address recorded in Git on restore.
SERVICES="$(kubectl get services -A -o custom-columns=NS:.metadata.namespace,NAME:.metadata.name,IP:.spec.clusterIP --no-headers)"
SERVICE_IP="$(awk -v ns="$NAMESPACE" '$1==ns && $2=="gitlab-vpn" {print $3}' <<< "$SERVICES")"
if [[ -z "$SERVICE_IP" ]]; then
  SERVICE_IP="$(awk '$1=="clusterIP:" {print $2}' "$OUT/service.yaml")"
  if [[ -z "$SERVICE_IP" ]]; then
    API_IP="$(awk '$1=="default" && $2=="kubernetes" {print $3}' <<< "$SERVICES")"
    [[ "$API_IP" == *.1 ]] || { echo 'Set an available IPv4 clusterIP in service.yaml' >&2; exit 1; }
    for suffix in 12 13 14 11 9 8 7 6 5 4 3 2; do
      candidate="${API_IP%.*}.$suffix"
      if ! awk -v ip="$candidate" '$3==ip {used=1} END {exit !used}' <<< "$SERVICES"; then
        SERVICE_IP="$candidate"
        break
      fi
    done
  fi
  if [[ -z "$SERVICE_IP" ]] || awk -v ip="$SERVICE_IP" '$3==ip {used=1} END {exit !used}' <<< "$SERVICES"; then
    echo 'Choose a free clusterIP in service.yaml before sealing.' >&2
    exit 1
  fi
fi
[[ "$SERVICE_IP" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || exit 1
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
IFS= read -r -p 'GitLab IPv4 inside VPN [10.10.146.253]: ' TARGET <&3
TARGET="${TARGET:-10.10.146.253}"
[[ "$TARGET" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || exit 1
IFS= read -r -s -p 'OpenVPN username: ' VPN_USER <&3
printf '\n' >&3
IFS= read -r -s -p 'OpenVPN password: ' VPN_PASSWORD <&3
printf '\n' >&3
[[ -n "$VPN_USER" && -n "$VPN_PASSWORD" ]] || exit 1
seal_vpn() {
  kubeseal --raw --scope strict --cert "$STAGE/cert.pem" \
    --namespace "$NAMESPACE" --name gitlab-vpn
}
PROFILE_DATA="$(sed -E 's/\r$//; /^[[:space:]]*(auth-user-pass|dev|redirect-gateway|redirect-private|route|route-ipv6)([[:space:]]|$)/d' "$PROFILE" | seal_vpn)"
CREDENTIALS="$(printf '%s\n%s\n' "$VPN_USER" "$VPN_PASSWORD" | seal_vpn)"
unset VPN_USER VPN_PASSWORD
ADDRESS="$(printf '%s' "$TARGET" | seal_vpn)"
cat > "$STAGE/vpn-auth.yaml" <<EOF
apiVersion: bitnami.com/v1alpha1
kind: SealedSecret
metadata:
  name: gitlab-vpn
  namespace: $NAMESPACE
  annotations:
    argocd.argoproj.io/sync-wave: "-1"
spec:
  encryptedData:
    client.ovpn: $PROFILE_DATA
    credentials: $CREDENTIALS
    gitlab-ip: $ADDRESS
EOF
VALUES="$ROOT/helm-values/external-gitlab-runner/values.yaml"
awk -v ip="$SERVICE_IP" '$1=="clusterIP:" {next} {print} /^spec:$/ {print "  clusterIP: " ip}' \
  "$OUT/service.yaml" > "$STAGE/service.yaml"
sed -E "s|ip: \"[0-9.]+\" # gitlab-vpn|ip: \"$SERVICE_IP\" # gitlab-vpn|" "$VALUES" > "$STAGE/values.yaml"
grep -Fq "ip: \"$SERVICE_IP\" # gitlab-vpn" "$STAGE/values.yaml"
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
  - vpn-auth.yaml
  - service.yaml
  - vpn.yaml
EOF
if [[ -f "$OUT/gitlab-ca.yaml" ]]; then
  printf '  - gitlab-ca.yaml\n' >> "$STAGE/kustomization.yaml"
fi
mv -- "$STAGE/values.yaml" "$VALUES"
mv -- "$STAGE/service.yaml" "$OUT/service.yaml"
mv -- "$STAGE/vpn-auth.yaml" "$OUT/vpn-auth.yaml"
mv -- "$STAGE/$NAME.yaml" "$OUT/$NAME.yaml"
mv -- "$STAGE/kustomization.yaml" "$OUT/kustomization.yaml"
echo "SealedSecret written to $OUT. Review and commit the changes. No resources were applied." >&3
