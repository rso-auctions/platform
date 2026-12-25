# 12 Event sourcing in CQRS

## Zakaj dražba shranjuje dogodke

Pri dražbi ni pomembna samo zadnja cena, ampak tudi, kako je nastala: kdo je ponudil, kdaj, kdo je takrat vodil in ali
je ponudba podaljšala dražbo. Če bi storitev hranila samo trenutno stanje, bi ta zgodovina izginila ob vsaki ponudbi.
Zato auction-service shranjuje **dogodke** (event sourcing), trenutno stanje pa iz njih izračuna. Branje poteka iz
ločenih tabel, pripravljenih za prikaz (CQRS).

catalog-service tega nima. Predmet je preprost zapis s stanjem, zato bi mu dnevnik dogodkov prinesel samo več dela.

## Dogodki ene dražbe

Vsaka dražba ima svoj tok v tabeli `auction_events`, z verzijami 1, 2, 3 brez lukenj. Vrstice se samo dodajajo.

| Verzija | Dogodek | Kaj se je zgodilo |
| --- | --- | --- |
| 1 | `AuctionScheduled` | prodajalka razpiše Vespo, izklicna cena 1800 €, s posnetkom predmeta iz kataloga |
| 2 | `AuctionStarted` | nastopi čas začetka |
| 3 | `BidPlaced` | Ana ponudi do 2300 €: vodi pri 1800 € |
| 4 | `BidPlaced` | Bor ponudi do 2100 €: Ana še vodi, cena 2110 € |
| 5 | `AuctionEnded` | čas poteče: `SOLD`, kupi Ana za 2110 € |

`BidPlaced` ne shrani samo ponudbe, ampak tudi njen **izid** (cena, kdo vodi, novi konec). Tabela korakov višanja se
lahko med dražbo spremeni (poglavje [14](14-konfiguracija.md)). Če bi se izid ob vsakem branju računal znova, bi nova
pravila spremenila staro zgodovino.

## Kaj se zgodi ob ponudbi

```mermaid
sequenceDiagram
    actor K as Kupec
    participant S as BiddingService
    participant D as auction_events
    participant P as AuctionProjection
    participant R as bralni modeli
    K->>S: POST /auctions/{id}/bids (do 2300 €)
    S->>D: preberi dogodke dražbe
    S->>S: zgradi Auction in jo vprašaj, ali ponudba velja
    S->>D: dodaj BidPlaced kot verzijo n + 1
    S->>P: uporabi dogodek
    P->>R: cena, vodilni, zgodovina
    S-->>K: vodiš, cena 1800 €
```

1. Storitev prebere dogodke dražbe (pri dolgih od zadnjega [posnetka stanja](#dolge-dražbe) naprej) in iz njih zgradi objekt
   [`Auction`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/domain/Auction.java).
   V njem so vsa pravila licitiranja, brez baze in ure.
2. `Auction` ponudbo zavrne ali vrne dogodek `BidPlaced`.
3. Dogodek se zapiše kot naslednja verzija. Če sta dve ponudbi hkrati prebrali isto stanje, obe želita isto verzijo.
   Enolični ključ `(stream_id, version)` spusti skozi samo prvo, druga znova prebere dogodke in poskusi še enkrat
   (**optimistično zaklepanje**). Nobena ponudba se ne odloča na podlagi zastarele cene.
4. V isti transakciji projekcija posodobi bralne modele.

## Ločena modela za pisanje in branje

| | Pisanje | Branje |
| --- | --- | --- |
| Tabele | `auction_events`, `auction_snapshots`, `open_auctions` | `auction_summaries`, `auction_bids`, `auction_bidders` |
| Koda | `AuctionCommandService`, `BiddingService`, `AuctionLifecycle` | `AuctionQueryService` |
| Vprašanje | "ali se to sme zgoditi?" | "kaj pokažem?" |
| Oblika | en tok na dražbo | ena vrstica na dražbo, na ponudbo ali na licitatorja, z indeksi za seznam |

Edina povezava med njima je
[`AuctionProjection`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/projections/AuctionProjection.java).
Samo ta piše v bralne modele in pri tem uporablja samo dogodek. Teče v isti transakciji kot zapis dogodka, zato kupec
takoj po ponudbi vidi novo ceno. Druga možnost je asinhrona projekcija prek NATS. Pisanje bi bilo malo hitrejše, a bi
kupec po uspešni ponudbi lahko še videl staro ceno, česar na dražbi nočemo.

## Obnova stanja s predvajanjem dogodkov

Ker so bralni modeli v celoti izpeljani, jih lahko izbrišemo in zgradimo znova. To pride prav po napaki v projekciji
ali kadar bralni model dobi nov stolpec, katerega vrednost je v starih dogodkih.

`POST /auction/api/v1/admin/projections/rebuild` (vloga `tenant-admin`) to naredi za enega najemnika
([`ProjectionRebuilder`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/projections/ProjectionRebuilder.java)):

1. prepreči dodajanje novih dogodkov tega najemnika (branje teče naprej);
2. izbriše tri bralne modele;
3. po vrsti prebere vse dogodke in jih spusti skozi isto projekcijo, ki obdeluje nove;
4. potrdi transakcijo. Bralci do takrat vidijo stare podatke, neuspešna obnova pa ne spremeni ničesar.

Predvajanje ne pošilja dogodkov v NATS in ne preverja pravil. Kar se je zgodilo, se je zgodilo.

## Kako se preveri

Lokalno (Compose z demo podatki). Prijava kot `avto-admin`, žeton v `$TOKEN`:

```shell
docker compose -f compose/compose.yaml exec auction-db psql -U auction \
  -c "delete from tenant_avto.auction_summaries" -c "delete from tenant_avto.auction_bids"
curl http://avto.auctions.localhost:8000/auction/api/v1/auctions        # "totalCount":0
curl -X POST -H "Authorization: Bearer $TOKEN" \
  http://avto.auctions.localhost:8000/auction/api/v1/admin/projections/rebuild
curl http://avto.auctions.localhost:8000/auction/api/v1/auctions        # spet vse, iste cene
```

Preizkus 25. 12. 2026: po ponudbi 2600 € je imela Vespa ceno 2510 €. Po izbrisu je API zanjo vrnil 404. Obnova je
predvajala 22 dogodkov petih dražb v 43 ms, nato je bila Vespa spet na 2510 € s štirimi ponudbami. Obnova je popravila
tudi eno dražbo, ki ji je v lokalni bazi manjkal izid.

Samodejni testi v auction-service:

- `AuctionTest`: pravila licitiranja in gradnja dražbe iz dogodkov;
- `BiddingTest`: sočasne ponudbe, od katerih se nobena ne izgubi;
- `ProjectionRebuildTest`: bralni modeli so pobrisani in pokvarjeni, po obnovi API vrne točno isto kot prej; dnevnik,
  ki ga ni mogoče prebrati, bralnih modelov ne spremeni; obnova je dovoljena samo skrbniku tega najemnika.

## Dolge dražbe

Da ponudba pri priljubljeni dražbi ne bere tisočev dogodkov, storitev po vsakih 50 dogodkih shrani posnetek stanja
(`auction_snapshots`) in naslednjič začne pri njem. Posnetek je samo bližnjica: brez njega se stanje izračuna iz vseh
dogodkov in je enako. Kako smo to potrebo odkrili in koliko je pomagalo, je v poglavju [20](20-metrike.md).

## Omejitve

- Med obnovo ponudbe tega najemnika čakajo, začetki in konci dražb pa lahko zamudijo tudi pri drugih. Pri nekaj tisoč
  dogodkih je to kratek trenutek. Za zelo velik dnevnik bi bralne modele gradili v novih tabelah in jih na koncu
  zamenjali.
- Dogodkov se ne briše, zato v njih ostanejo identifikatorji uporabnikov iz Keycloaka (ne pa imena in naslovi).
