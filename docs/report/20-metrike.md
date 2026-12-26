# 20 Zbiranje metrik

## Kaj spremljamo in zakaj

Pri dražbah je najbolj občutljiv trenutek konec priljubljene dražbe: veliko ljudi licitira hkrati, vsak pričakuje
odgovor takoj. Zato nas zanimajo tri vprašanja: ali ponudbe prihajajo skozi, kako hitro in kaj jih upočasnjuje.

Obe storitvi svoje meritve objavljata na `/q/metrics`. **Prometheus** jih v gruči vsakih 15 sekund prebere z vseh podov in
hrani 7 dni, **Grafana** jih nariše na nadzorni plošči *RSO Auctions*.

```mermaid
flowchart LR
    A[auction-service<br>vsi podi] -- /auction/q/metrics --> P[(Prometheus)]
    C[catalog-service<br>vsi podi] -- /catalog/q/metrics --> P
    P -- PromQL --> G[Grafana<br>RSO Auctions]
```

Prometheus pode poišče sam prek Kubernetesa, po oznaki `app.kubernetes.io/name`. Ko dodamo repliko ali namespace
premium najemnika, ni treba nastaviti ničesar.

| Metrika | Kaj pove |
| --- | --- |
| `http_server_requests_seconds` | koliko zahtev in kako dolgo trajajo, po poti (iz Quarkusa) |
| `auction_bids_total` | ponudbe po izidu: sprejeta, prenizka, dražba ni aktivna, trk |
| `auction_bid_conflicts_total` | kolikokrat je drugo ponudbo kdo prehitel in je morala poskusiti znova |
| `auction_replay_events`, `auction_replay_seconds` | koliko dogodkov prebere ena ponudba in koliko časa to traja |
| `auction_active`, `auction_live_streams` | dražbe v teku in odprti tokovi cene v živo |
| `auction_events_unpublished` | dogodki, ki še čakajo na NATS |
| `catalog_auction_events_total` | kaj je katalog naredil s prejetimi dogodki |
| `catalog_photo_checks_total` | izidi samodejnega pregleda fotografij: brez najdb, opozorilo, ni pregledana ([9](09-zunanji-api.md)) |
| `jvm_*`, `agroal_*` | pomnilnik, čiščenje pomnilnika, povezave do baze (iz Quarkusa) |

Metrike dražb imajo oznako `tenant`, zato lahko na plošči izberemo samo enega najemnika. Identifikatorja dražbe
ali uporabnika v oznakah ni: vsaka vrednost oznake je v Prometheusu nova časovna vrsta, teh pa bi bilo hitro na tisoče.

## Kako so metrike izboljšale aplikacijo

Dražba je shranjena kot niz dogodkov (poglavje [12](12-event-sourcing-cqrs.md)). Pred vsako ponudbo je storitev
prebrala vse dogodke dražbe in iz njih zgradila trenutno stanje. Pri dražbi z desetimi ponudbami se to ne pozna. Kaj pa
pri nekaj tisoč?

### 1. Meritev

[`loadtest/run.sh`](../../loadtest/run.sh) ustvari dražbo, na katero 20 kupcev skupaj odda 40 ponudb na sekundo, tri
minute. Uporablja k6 in lokalno okolje Docker Compose, kjer ima auction-service 512 MiB pomnilnika, enako kot v gruči.

Po približno dveh minutah in tretjini, pri približno 5500 ponudbah, se je storitev **ugasnila**: `OutOfMemoryError`.

### 2. Kje je vzrok

Levi del grafov (od 13:17 do 13:19) kaže pot do tja. Spodaj levo raste število dogodkov, ki jih prebere vsaka
ponudba, in z njim vse drugo: čas gradnje dražbe, trajanje ponudbe in trki. Počasnejša ponudba je namreč dlje časa
odprta za to, da jo druga prehiti, in takrat vse dogodke prebere še enkrat.

![Nadzorna plošča: levo pred popravkom, desno po njem](img/20-licitiranje-pred-in-po.png)

Baza ni bila ozko grlo, saj na povezavo ni čakal nihče. Težava je bil pomnilnik: tik pred koncem je storitev zanj
porabila približno 1 GB na sekundo, samo za branje starih dogodkov.

### 3. Popravek

Storitev po vsakih 50 dogodkih shrani **posnetek stanja** dražbe (snapshot) v tabelo `auction_snapshots`. Naslednja
ponudba prebere posnetek in samo dogodke za njim, torej največ okrog 50 namesto vseh.

Dogodki ostajajo edini vir resnice. Posnetek je le bližnjica, ki jo lahko kadar koli pobrišemo. Zapiše se v isti
transakciji kot dogodek, zato ne more vsebovati ponudbe, ki ni bila sprejeta. Ima tudi številko sheme: ko se koda, ki
bere dogodke, spremeni, številko povečamo in stari posnetki se ne upoštevajo več.

Koda: [`AuctionStore`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/persistence/AuctionStore.java).

### 4. Ponovna meritev

Isti test, iste nastavitve (desni del grafov, od 13:21 naprej):

| | Pred | Po |
| --- | --- | --- |
| Sprejetih ponudb | 5515, nato izpad | 7201 (vse) |
| Zavrnjenih, ker so bile ob prihodu že prenizke | 119 | 0 |
| Neuspelih ali neposlanih | 1566 | 0 |
| p95 trajanja, prva tretjina testa | 10,6 ms | 6,7 ms |
| p95 trajanja, zadnja minuta (pred izpadom) | 47 ms, narašča | 9 ms, stalno |
| p99 trajanja, zadnja minuta (pred izpadom) | 181 ms, narašča | 10 ms, stalno |
| Prebranih dogodkov na ponudbo, na koncu | več kot 5000 | 24,5 v povprečju |
| Poraba novega pomnilnika | do 1 GB/s, narašča | 18 MB/s, stalno |
| Trki na ponudbo | do 0,14 | 0 |

Prva tretjina je iz izpisa k6, zadnja minuta pa iz Prometheusa, ki šteje samo ponudbe z odgovorom.

Trajanje ponudbe zdaj ni več odvisno od tega, koliko ponudb dražba že ima. Za občutek, koliko rezerve je ostalo, smo
test ponovili s 200 ponudbami na sekundo eno minuto: vse so dobile odgovor, p95 je bil po k6 pod 3 ms.

Meritve so z enega prenosnika, zato absolutne številke za gručo ne veljajo. Primerjava pred in po velja, ker je bilo
okolje obakrat isto.

## Kako preveriti

Lokalno, ko teče Docker Compose z demo uporabniki:

```shell
cd compose && docker compose --profile monitoring up -d && cd ..
loadtest/run.sh
```

Grafana je na <http://localhost:3000>, plošča *RSO Auctions*. V gruči se Prometheus in Grafana namestita iz uradnih
Helm chartov z nastavitvami v [`values/prometheus.yaml`](../../values/prometheus.yaml) in
[`values/grafana.yaml`](../../values/grafana.yaml). Nameščena sta tudi na AKS (poglavje [8](08-oblak.md)).

Plošča je datoteka v repozitoriju
([`monitoring/dashboards/auctions.json`](../../monitoring/dashboards/auctions.json)), zato je povsod enaka in gre čez
pregled kot koda.

## Omejitve

- Prometheus in Grafana sta brez podvojitve. Če se ustavita, aplikacija dela naprej, v grafih pa ostane luknja.
- Meritve se hranijo 7 dni.
- Od zunaj nista dostopna, do Grafane pridemo s `kubectl port-forward`.
