#!/bin/sh
# Demo items (catalog) and auctions (auction-service read model) for Docker Compose only. Fixed ids, so running it
# again adds nothing; it only moves the auctions' end times forward again.
set -eu

CATALOG=postgresql://catalog:catalog@catalog-db/catalog
AUCTION=postgresql://auction:auction@auction-db/auction

# Wait until both services have migrated the last tenant schema (tech) to the columns used below.
wait_for() { # url schema table column
  for _ in $(seq 1 90); do
    found=$(psql -tA "$1" -c "select 1 from information_schema.columns where table_schema = '$2' and table_name = '$3' and column_name = '$4'" 2>/dev/null || true)
    [ "$found" = 1 ] && return 0
    sleep 2
  done
  echo "timed out waiting for $2.$3.$4" >&2
  exit 1
}
for tenant in avto tech; do
  wait_for "$CATALOG" "tenant_$tenant" items reviewed_at
  wait_for "$AUCTION" "tenant_$tenant" auction_summaries last_event_version
done

for file in avto-seller-id avto-moderator-id tech-seller-id tech-moderator-id; do
  [ -s "/seed/$file" ] || { echo "/seed/$file is missing or empty; run demo-users first" >&2; exit 1; }
done
AVTO_SELLER=$(cat /seed/avto-seller-id)
AVTO_MODERATOR=$(cat /seed/avto-moderator-id)
TECH_SELLER=$(cat /seed/tech-seller-id)
TECH_MODERATOR=$(cat /seed/tech-moderator-id)

psql -v ON_ERROR_STOP=1 -q "$CATALOG" <<SQL
insert into tenant_avto.items
  (id, seller_id, title, description, category_id, status, created_at, updated_at, version, submitted_at, reviewed_by, reviewed_at)
values
  ('a0000000-0000-4000-8000-000000000001', '$AVTO_SELLER', 'Volkswagen Golf 1.6 TDI, 2016', 'Redno servisiran, 142.000 km, prvi lastnik.', '8e3d4f50-483a-44d5-8b21-dab0b533e64b', 'IN_AUCTION', now() - interval '9 days', now() - interval '2 days', 2, now() - interval '8 days', '$AVTO_MODERATOR', now() - interval '7 days'),
  ('a0000000-0000-4000-8000-000000000002', '$AVTO_SELLER', 'Vespa Primavera 125, 2021', 'Malo vožena, garažirana, 6.300 km.', '8e3d4f50-483a-44d5-8b21-dab0b533e64b', 'IN_AUCTION', now() - interval '6 days', now() - interval '1 day', 2, now() - interval '5 days', '$AVTO_MODERATOR', now() - interval '4 days'),
  ('a0000000-0000-4000-8000-000000000003', '$AVTO_SELLER', 'Renault Clio 1.2, 2012', 'Ohranjen, nova zimska kolesa.', '8e3d4f50-483a-44d5-8b21-dab0b533e64b', 'IN_AUCTION', now() - interval '4 days', now() - interval '3 days', 2, now() - interval '4 days', '$AVTO_MODERATOR', now() - interval '3 days'),
  ('a0000000-0000-4000-8000-000000000004', '$AVTO_SELLER', 'Kolo Rog Ljubljana, retro', 'Obnovljeno cestno kolo iz osemdesetih.', '777daa66-9077-4543-9d4a-06bca2eccd3e', 'APPROVED', now() - interval '3 days', now() - interval '2 days', 2, now() - interval '3 days', '$AVTO_MODERATOR', now() - interval '2 days'),
  ('a0000000-0000-4000-8000-000000000005', '$AVTO_SELLER', 'Avtoradio Blaupunkt, 1985', 'Deluje, z originalnim okvirjem.', '2ad595c4-ae08-4973-be76-cf80f016e986', 'APPROVED', now() - interval '2 days', now() - interval '1 day', 2, now() - interval '2 days', '$AVTO_MODERATOR', now() - interval '1 day'),
  ('a0000000-0000-4000-8000-000000000006', '$AVTO_SELLER', 'Fiat 500 1.2 Lounge, 2015', 'Panoramska streha, servisna knjiga.', '8e3d4f50-483a-44d5-8b21-dab0b533e64b', 'PENDING_REVIEW', now() - interval '1 day', now() - interval '5 hours', 1, now() - interval '5 hours', null, null),
  ('a0000000-0000-4000-8000-000000000007', '$AVTO_SELLER', 'Strešni kovček Thule', null, '8e3d4f50-483a-44d5-8b21-dab0b533e64b', 'DRAFT', now() - interval '2 hours', now() - interval '2 hours', 0, null, null, null),
  ('a0000000-0000-4000-8000-000000000009', '$AVTO_SELLER', 'Zastava 750, 1978', 'Oldtimer z veljavno registracijo.', '8e3d4f50-483a-44d5-8b21-dab0b533e64b', 'SOLD', now() - interval '20 days', now() - interval '6 days', 4, now() - interval '20 days', '$AVTO_MODERATOR', now() - interval '19 days')
on conflict (id) do nothing;

insert into tenant_avto.items
  (id, seller_id, title, description, category_id, status, created_at, updated_at, version, submitted_at, reviewed_by, reviewed_at, rejection_reason)
values
  ('a0000000-0000-4000-8000-000000000008', '$AVTO_SELLER', 'Platišča 15"', 'Komplet štirih.', '8e3d4f50-483a-44d5-8b21-dab0b533e64b', 'REJECTED', now() - interval '3 days', now() - interval '2 days', 2, now() - interval '3 days', '$AVTO_MODERATOR', now() - interval '2 days', 'Dodajte dimenzije in stanje pnevmatik.')
on conflict (id) do nothing;

insert into tenant_tech.items
  (id, seller_id, title, description, category_id, status, created_at, updated_at, version, submitted_at, reviewed_by, reviewed_at)
values
  ('b0000000-0000-4000-8000-000000000001', '$TECH_SELLER', 'MacBook Pro 14", M3, 18 GB', 'Kupljen 2024, baterija 96 %.', '2ad595c4-ae08-4973-be76-cf80f016e986', 'IN_AUCTION', now() - interval '5 days', now() - interval '1 day', 2, now() - interval '5 days', '$TECH_MODERATOR', now() - interval '4 days'),
  ('b0000000-0000-4000-8000-000000000002', '$TECH_SELLER', 'Sony WH-1000XM5', 'Brezžične slušalke, s torbico.', '2ad595c4-ae08-4973-be76-cf80f016e986', 'APPROVED', now() - interval '3 days', now() - interval '2 days', 2, now() - interval '3 days', '$TECH_MODERATOR', now() - interval '2 days'),
  ('b0000000-0000-4000-8000-000000000003', '$TECH_SELLER', 'Iskra ETA 80, telefon', 'Zbirateljski kos, deluje.', '777daa66-9077-4543-9d4a-06bca2eccd3e', 'APPROVED', now() - interval '2 days', now() - interval '1 day', 2, now() - interval '2 days', '$TECH_MODERATOR', now() - interval '1 day')
on conflict (id) do nothing;
SQL

psql -v ON_ERROR_STOP=1 -q "$AUCTION" <<SQL
insert into tenant_avto.auction_summaries (id, item_id, title, status, current_price, currency, ends_at, last_event_version, updated_at)
values
  ('c0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001', 'Volkswagen Golf 1.6 TDI, 2016', 'ACTIVE', 8450.00, 'EUR', now() + interval '47 minutes', 12, now()),
  ('c0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000002', 'Vespa Primavera 125, 2021', 'ACTIVE', 2310.00, 'EUR', now() + interval '1 day 3 hours', 5, now()),
  ('c0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000003', 'Renault Clio 1.2, 2012', 'SCHEDULED', 1500.00, 'EUR', now() + interval '6 days', 1, now())
-- Running it again restarts the countdowns.
on conflict (id) do update set ends_at = excluded.ends_at, updated_at = excluded.updated_at;

insert into tenant_tech.auction_summaries (id, item_id, title, status, current_price, currency, ends_at, last_event_version, updated_at)
values
  ('d0000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001', 'MacBook Pro 14", M3, 18 GB', 'ACTIVE', 1180.00, 'EUR', now() + interval '3 hours 20 minutes', 9, now())
-- Running it again restarts the countdowns.
on conflict (id) do update set ends_at = excluded.ends_at, updated_at = excluded.updated_at;
SQL
echo "demo items and auctions in place"
