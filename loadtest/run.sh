#!/bin/bash
# Load test of bidding on the local Docker Compose stack: makes a new auction and lets 20 bidders bid on it.
#   loadtest/run.sh [bids per second, default 40] [seconds, default 180]
# Needs the stack with the demo users (README, Docker Compose). Bids go straight to auction-service: through the
# gateway of the cluster the rate limit would refuse them, and it is the service that is measured.
set -euo pipefail
cd "$(dirname "$0")/../compose"

RATE=${1:-40}
SECONDS_TO_RUN=${2:-180}
BIDDERS=20
K6=docker.io/grafana/k6:2.4.0
REALM=rso-auctions
ORIGIN=http://avto.auctions.localhost:8000
TMP=$(mktemp -d)
CLIENT=
# The demo users' password; the same is set for the load test's bidders.
PASSWORD=$(sed -n 's/^PASSWORD=//p' demo/users.sh)

[ "$SECONDS_TO_RUN" -le 270 ] || { echo "at most 270 seconds: the bidders' tokens live for 300" >&2; exit 1; }

kc() { docker compose exec -T keycloak /opt/keycloak/bin/kcadm.sh "$@"; }
# Passwords for tokens are normally refused (browsers sign in with a redirect); allowed only while tokens are fetched.
password_grant() { kc update "clients/$CLIENT" -r $REALM -s directAccessGrantsEnabled="$1"; }
cleanup() {
  if [ -n "$CLIENT" ]; then password_grant false || echo "turn off direct access grants of auction-web" >&2; fi
  rm -rf "$TMP"
}
trap cleanup EXIT

token() { # username
  curl -sf "http://auctions.localhost:8000/auth/realms/$REALM/protocol/openid-connect/token" \
    -d grant_type=password -d client_id=auction-web -d "username=$1" --data-urlencode "password=$PASSWORD" |
    jq -r .access_token
}
api() { # token method path [body]
  curl -sf -X "$2" "$ORIGIN$3" -H "Authorization: Bearer $1" -H 'Content-Type: application/json' ${4:+-d "$4"}
}

echo "Preparing $BIDDERS bidders"
kc config credentials --server http://localhost:8080/auth --realm master --user admin --password admin >/dev/null 2>&1
for n in $(seq -w 1 $BIDDERS); do
  user=avto-load-$n
  if [ -z "$(kc get users -r $REALM -q username="$user" -q exact=true --fields id --format csv --noquotes)" ]; then
    kc create users -r $REALM -s username="$user" -s enabled=true -s emailVerified=true -s email="$user@demo.test" \
      -s firstName=Load -s lastName="$n" -s 'attributes.tenant=["avto"]' >/dev/null 2>&1
  fi
  # Always, so a run that was stopped half-way is repaired.
  kc set-password -r $REALM --username "$user" --new-password "$PASSWORD"
  kc add-roles -r $REALM --uusername "$user" --rolename bidder
done
# Before the tokens are fetched: they live for 5 minutes, and the first download can take long.
docker pull -q $K6 >/dev/null

CLIENT=$(kc get clients -r $REALM -q clientId=auction-web --fields id --format csv --noquotes | tr -d '\r')
password_grant true
seller=$(token avto-prodajalec)
moderator=$(token avto-moderator)
category=$(api "$seller" GET /catalog/api/v1/categories | jq -r '[.. | .id? // empty][0]')
item=$(api "$seller" POST /catalog/api/v1/items "{\"title\":\"Obremenitveni test $(date +%H:%M:%S)\",\"categoryId\":\"$category\"}")
id=$(jq -r .id <<<"$item")
item=$(api "$seller" POST "/catalog/api/v1/items/$id/submit" "{\"version\":$(jq .version <<<"$item")}")
api "$moderator" POST "/catalog/api/v1/moderation/items/$id/approve" "{\"version\":$(jq .version <<<"$item")}" >/dev/null
ends=$(jq -rn 'now + 86400 | todate')
auction=$(api "$seller" POST /auction/api/v1/auctions "{\"itemId\":\"$id\",\"startingPrice\":100,\"endsAt\":\"$ends\"}" | jq -r .id)
for n in $(seq -w 1 $BIDDERS); do token "avto-load-$n"; done | jq -R . | jq -s . >"$TMP/tokens.json"
password_grant false

echo "Auction $auction: $RATE bids per second for $SECONDS_TO_RUN s"
# As this user: the directory with the tokens is readable by nobody else.
docker run --rm --user "$(id -u):$(id -g)" --network rso-auctions_default -v "$PWD/../loadtest:/scripts:ro" -v "$TMP:/run:ro" \
  -e RATE="$RATE" -e DURATION="$SECONDS_TO_RUN" -e AUCTION_ID="$auction" -e AUCTION_URL=http://auction-service:8080/auction \
  -e K6_NO_USAGE_REPORT=true $K6 run --quiet /scripts/bids.js
