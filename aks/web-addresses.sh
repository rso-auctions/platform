#!/bin/bash
# Writes the addresses of the web app from values/keycloak-aks.yaml into the running realm on AKS: Keycloak imports the
# realm file only once, so a new base domain or tenant does not reach it by itself. Run it after helm upgrade of keycloak.
set -euo pipefail
cd "$(dirname "$0")/.."

k() { kubectl --context rso-cluster -n rso "$@"; }
secret() { k get secret "$1" -o jsonpath="{.data.$2}" | base64 -d; }

# The realm as the chart renders it for AKS, only the client's addresses.
client=$(helm template keycloak helm/keycloak -f values/keycloak.yaml -f values/keycloak-aks.yaml \
  -s templates/realm-configmap.yaml | python3 -c '
import json, sys
text = sys.stdin.read()
realm, _ = json.JSONDecoder().raw_decode(text[text.index("{"):])
client = next(c for c in realm["clients"] if c["clientId"] == "auction-web")
logout = "post.logout.redirect.uris"
print(json.dumps({"redirectUris": client["redirectUris"], "webOrigins": client["webOrigins"],
                  "attributes": {logout: client["attributes"][logout]}}))')

k exec -i deploy/keycloak -- bash -s <<REMOTE
set -euo pipefail
export HOME=/tmp
kc=/opt/keycloak/bin/kcadm.sh
\$kc config credentials --server http://localhost:8080/auth --realm master \
  --user '$(secret keycloak-admin username)' --password '$(secret keycloak-admin password)' >/dev/null
id=\$(\$kc get clients -r rso-auctions -q clientId=auction-web --fields id --format csv --noquotes)
echo '$client' | \$kc update "clients/\$id" -r rso-auctions -m -f -
\$kc get "clients/\$id" -r rso-auctions --fields redirectUris,webOrigins
REMOTE
