#!/bin/sh
# Demo items (catalog) and auctions (auction-service: events, open auctions and read models) for Docker Compose only.
# Fixed ids: running it again adds nothing, but puts the demo auctions back to their first state, with new end times.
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
  wait_for "$CATALOG" "tenant_$tenant" items auction_id
  wait_for "$AUCTION" "tenant_$tenant" auction_snapshots state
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

-- The items of the demo auctions that may have ended since the last run.
update tenant_avto.items set status = 'IN_AUCTION', auction_id = null
  where id in ('a0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000003');
update tenant_tech.items set status = 'IN_AUCTION', auction_id = null
  where id = 'b0000000-0000-4000-8000-000000000001';
SQL

# One demo auction the way auction-service would have written it: events first, read models from them. The bids give
# the outcome of each bid (price, leader), as the events do; they follow the default increment table. The events are
# marked as published: the catalog above already has the matching items.
psql -v ON_ERROR_STOP=1 -q "$AUCTION" <<SQL
create function pg_temp.demo_auction(
  tenant text, auction uuid, item uuid, seller text, title text, category text, starting numeric, reserve numeric,
  starts timestamptz, ends timestamptz, bids jsonb) returns void language plpgsql as \$\$
declare
  bid record;
  v int := 1;
  price numeric := starting;
  leader text;
  met boolean := false;
  bidders text[] := '{}';
  common jsonb := jsonb_build_object('auctionId', auction, 'tenantId', tenant, 'itemId', item);
  created timestamptz := least(starts, now()) - interval '1 hour';
begin
  starts := date_trunc('milliseconds', starts);
  ends := date_trunc('milliseconds', ends);
  perform set_config('search_path', 'tenant_' || tenant, true);
  delete from auction_events where stream_id = auction;
  delete from auction_snapshots where stream_id = auction;
  delete from open_auctions where item_id = item;
  delete from auction_bids where auction_id = auction;
  delete from auction_bidders where auction_id = auction;
  delete from auction_summaries where id = auction;

  insert into auction_events (event_id, stream_id, version, type, schema_version, payload, occurred_at, published_at)
    values (gen_random_uuid(), auction, 1, 'AuctionScheduled', 1, common || jsonb_build_object(
      'sellerId', seller, 'title', title, 'categoryCode', category, 'thumbnailUrl', null, 'startingPrice', starting,
      'reservePrice', reserve, 'currency', 'EUR', 'startsAt', starts, 'endsAt', ends), created, now());
  if starts <= now() then
    v := v + 1;
    insert into auction_events (event_id, stream_id, version, type, schema_version, payload, occurred_at, published_at)
      values (gen_random_uuid(), auction, v, 'AuctionStarted', 1,
        common || jsonb_build_object('startsAt', starts, 'endsAt', ends), starts, now());
  end if;

  for bid in select * from jsonb_to_recordset(bids) as b(bidder text, max numeric, price numeric, leader text)
  loop
    v := v + 1;
    price := bid.price;
    leader := bid.leader;
    met := reserve is not null and price >= reserve;
    if not bid.bidder = any (bidders) then
      bidders := bidders || bid.bidder;
    end if;
    insert into auction_events (event_id, stream_id, version, type, schema_version, payload, occurred_at, published_at)
      values (gen_random_uuid(), auction, v, 'BidPlaced', 1, common || jsonb_build_object(
        'bidderId', bid.bidder, 'maxAmount', bid.max, 'price', price, 'leaderId', leader, 'reserveMet', met,
        'endsAt', ends, 'bidCount', v - 2), starts + v * interval '37 minutes', now());
    insert into auction_bids (auction_id, version, bidder_number, amount, price, took_lead, placed_at)
      values (auction, v, array_position(bidders, bid.bidder),
        case when bid.bidder = leader then price else bid.max end, price, bid.bidder = leader,
        starts + v * interval '37 minutes');
    insert into auction_bidders (auction_id, bidder_id, bidder_number, max_amount, last_bid_at)
      values (auction, bid.bidder, array_position(bidders, bid.bidder), bid.max, starts + v * interval '37 minutes')
      on conflict (auction_id, bidder_id) do update
        set max_amount = excluded.max_amount, last_bid_at = excluded.last_bid_at;
  end loop;

  insert into auction_summaries (id, item_id, title, status, current_price, currency, starts_at, ends_at, bid_count,
      reserve, leader_id, last_event_version, updated_at)
    values (auction, item, title, case when starts <= now() then 'ACTIVE' else 'SCHEDULED' end, price, 'EUR', starts,
      ends, greatest(v - 2, 0), case when reserve is null then 'NONE' when met then 'MET' else 'NOT_MET' end, leader,
      v, now());

  if ends > now() then
    insert into open_auctions (item_id, auction_id, created_at, due_at)
      values (item, auction, created, case when starts <= now() then ends else starts end);
    return;
  end if;
  insert into open_auctions (item_id, auction_id, created_at, due_at) values (item, auction, created, null);
  v := v + 1;
  insert into auction_events (event_id, stream_id, version, type, schema_version, payload, occurred_at, published_at)
    values (gen_random_uuid(), auction, v, 'AuctionEnded', 1, common || jsonb_build_object(
      'outcome', 'SOLD', 'winnerId', leader, 'finalPrice', price, 'bidCount', v - 3, 'endedAt', ends), ends, now());
  update auction_summaries set status = 'ENDED', outcome = 'SOLD', last_event_version = v where id = auction;
end \$\$;

select pg_temp.demo_auction('avto', 'c0000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000001',
  '$AVTO_SELLER', 'Volkswagen Golf 1.6 TDI, 2016', 'VEHICLES', 5000.00, 8000.00,
  now() - interval '2 days', now() + interval '47 minutes', '[
    {"bidder": "demo-1", "max": 6000.00, "price": 5000.00, "leader": "demo-1"},
    {"bidder": "demo-2", "max": 5500.00, "price": 5510.00, "leader": "demo-1"},
    {"bidder": "demo-2", "max": 8000.00, "price": 8000.00, "leader": "demo-2"},
    {"bidder": "demo-3", "max": 8440.00, "price": 8010.00, "leader": "demo-3"},
    {"bidder": "demo-1", "max": 8400.00, "price": 8410.00, "leader": "demo-3"}]');
select pg_temp.demo_auction('avto', 'c0000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000002',
  '$AVTO_SELLER', 'Vespa Primavera 125, 2021', 'VEHICLES', 1800.00, null,
  now() - interval '1 day', now() + interval '1 day 3 hours', '[
    {"bidder": "demo-1", "max": 2300.00, "price": 1800.00, "leader": "demo-1"},
    {"bidder": "demo-2", "max": 2100.00, "price": 2110.00, "leader": "demo-1"},
    {"bidder": "demo-2", "max": 2500.00, "price": 2310.00, "leader": "demo-2"}]');
select pg_temp.demo_auction('avto', 'c0000000-0000-4000-8000-000000000003', 'a0000000-0000-4000-8000-000000000003',
  '$AVTO_SELLER', 'Renault Clio 1.2, 2012', 'VEHICLES', 1500.00, null,
  now() + interval '2 days', now() + interval '6 days', '[]');
select pg_temp.demo_auction('avto', 'c0000000-0000-4000-8000-000000000009', 'a0000000-0000-4000-8000-000000000009',
  '$AVTO_SELLER', 'Zastava 750, 1978', 'VEHICLES', 2500.00, 3000.00,
  now() - interval '13 days', now() - interval '6 days', '[
    {"bidder": "demo-1", "max": 3000.00, "price": 3000.00, "leader": "demo-1"},
    {"bidder": "demo-3", "max": 3400.00, "price": 3010.00, "leader": "demo-3"}]');
select pg_temp.demo_auction('tech', 'd0000000-0000-4000-8000-000000000001', 'b0000000-0000-4000-8000-000000000001',
  '$TECH_SELLER', 'MacBook Pro 14", M3, 18 GB', 'ELECTRONICS', 900.00, null,
  now() - interval '1 day', now() + interval '3 hours 20 minutes', '[
    {"bidder": "demo-1", "max": 1100.00, "price": 900.00, "leader": "demo-1"},
    {"bidder": "demo-2", "max": 1170.00, "price": 1110.00, "leader": "demo-2"},
    {"bidder": "demo-1", "max": 1300.00, "price": 1180.00, "leader": "demo-1"}]');
SQL
echo "demo items and auctions in place"
