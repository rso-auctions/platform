#!/bin/bash
# Demo users for Docker Compose only: a seller, a moderator, a bidder and an administrator in each tenant.
# Writes the sellers' and moderators' Keycloak ids to /seed for items.sh. Safe to run again: existing users are kept, and their password and
# roles are set again, so a run that stopped half-way is repaired.
set -euo pipefail

KC=/opt/keycloak/bin/kcadm.sh
REALM=rso-auctions
PASSWORD=demo-geslo-1

$KC config credentials --server http://keycloak:8080/auth --realm master \
  --user "$KC_BOOTSTRAP_ADMIN_USERNAME" --password "$KC_BOOTSTRAP_ADMIN_PASSWORD" >/dev/null

user() { # username tenant first last roles...
  local username=$1 tenant=$2 first=$3 last=$4
  shift 4
  if [[ -z "$($KC get users -r $REALM -q username="$username" -q exact=true --fields id --format csv --noquotes)" ]]; then
    $KC create users -r $REALM -s username="$username" -s enabled=true -s emailVerified=true \
      -s email="$username@demo.test" -s firstName="$first" -s lastName="$last" \
      -s "attributes.tenant=[\"$tenant\"]" >/dev/null
    echo "created $username"
  fi
  $KC set-password -r $REALM --username "$username" --new-password "$PASSWORD"
  for role in "$@"; do
    $KC add-roles -r $REALM --uusername "$username" --rolename "$role"
  done
}

user avto-prodajalec avto Petra Novak seller bidder
user avto-moderator avto Marko Kos moderator
user avto-kupec avto Ana Horvat bidder
user avto-admin avto Tina Bizjak tenant-admin
user tech-prodajalec tech Luka Zupan seller bidder
user tech-moderator tech Nina Krajnc moderator
user tech-kupec tech Jure Vidmar bidder
user tech-admin tech Rok Potok tenant-admin

for tenant in avto tech; do
  for role in seller:prodajalec moderator:moderator; do
    $KC get users -r $REALM -q username="$tenant-${role#*:}" -q exact=true --fields id --format csv --noquotes \
      >"/seed/$tenant-${role%%:*}-id"
  done
done
