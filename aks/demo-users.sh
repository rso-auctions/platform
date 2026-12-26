#!/bin/bash
# Demo users in Keycloak on AKS: those of Docker Compose (compose/demo/users.sh) and two for the tenant premium.
# The password in the repository is public, so the cluster gets a random one, kept only in the Secret demo-users.
# Safe to run again. Uses the current login of kubectl and Keycloak's bootstrap administrator.
set -euo pipefail
cd "$(dirname "$0")/.."

k() { kubectl --context rso-cluster -n rso "$@"; }
secret() { k get secret "$1" -o jsonpath="{.data.$2}" | base64 -d; }

if ! k get secret demo-users >/dev/null 2>&1; then
  k create secret generic demo-users --from-literal=password="$(openssl rand -hex 12)Aa1" >/dev/null
fi

{
  echo "export HOME=/tmp KC_BOOTSTRAP_ADMIN_USERNAME='$(secret keycloak-admin username)'"
  echo "export KC_BOOTSTRAP_ADMIN_PASSWORD='$(secret keycloak-admin password)'"
  # The same script with another password and address, without the last part (files for the demo items of Compose).
  sed -e "s|^PASSWORD=.*|PASSWORD='$(secret demo-users password)'|" \
    -e 's|http://keycloak:8080/auth|http://localhost:8080/auth|' \
    -e '/^for tenant in avto tech/,$d' compose/demo/users.sh
  echo 'user premium-prodajalec premium Eva Golob seller bidder'
  echo 'user premium-moderator premium Jan Oblak moderator'
} | k exec -i deploy/keycloak -- bash -s
