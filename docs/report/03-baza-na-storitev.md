# 3 Podatkovna baza za vsako mikrostoritev

## Kako je narejeno

Vsaka storitev ima svojo instanco PostgreSQL 18 s svojim uporabnikom in geslom. Do baze druge storitve ne more, ker
njenega gesla nima; do podatkov druge storitve pride prek gRPC (poglavje [17](17-graphql-grpc.md)) ali dogodkov
(poglavje [18](18-sporocilni-sistem.md)).

| Baza | Lastnik | Podatki |
| --- | --- | --- |
| `catalog-db` | catalog-service | `categories`, `items` |
| `auction-db` | auction-service | dnevnik dogodkov `auction_events`, `open_auctions`, bralni modeli `auction_summaries`, `auction_bids`, `auction_bidders` |
| `keycloak-db` | Keycloak | uporabniki in vloge |

Premium najemnik ima v svojem imenskem prostoru še lastni kopiji `catalog-db` in `auction-db` (poglavje
[10](10-vec-najemnikov.md)).

- **Namestitev.** Vse instance postavi isti chart [`helm/postgres`](../../helm/postgres) z drugimi vrednostmi.
  Geslo se ob prvi namestitvi ustvari naključno in obstaja samo v Kubernetes Secretu, ki ga bereta baza in njena
  storitev. V Gitu ga ni.
- **Shema.** Tabele ustvarja Liquibase ob zagonu storitve
  ([changelog kataloga](https://github.com/rso-auctions/catalog-service/tree/dev/src/main/resources/db/changelog),
  [changelog dražb](https://github.com/rso-auctions/auction-service/tree/dev/src/main/resources/db/changelog)). Vsaka
  sprememba je nova datoteka, stare se ne spreminjajo, zato pridejo vse baze po isti poti v isto stanje.
- **Pravila v bazi.** Kar mora držati tudi ob sočasnih zahtevah, varuje baza: `open_auctions` ima za ključ predmet
  (največ ena odprta dražba na predmet), `auction_events` ima enolična `(stream_id, version)` (dve ponudbi se ne
  moreta zapisati na isto mesto).

**Kaj storitvi delita in česa ne.** auction-service si ob razpisu shrani posnetek predmeta (naslov, kategorija) v svoj
dogodek. Podatek je podvojen namenoma: dražba teče naprej, tudi če katalog ne dela, in ostane taka, kot je bila
razpisana. Skupne tabele in poizvedbe prek obeh baz ni. Če zaslon potrebuje oboje, vmesnik pokliče obe storitvi.

**Zakaj relacijska baza.** Oba dela domene potrebujeta transakcije in enoličnost, ki jih relacijska baza zagotavlja.
Dogodki so v stolpcu `jsonb`, ker se njihova vsebina razlikuje po tipu. Posebna baza za dogodke ali NoSQL bi dodala
še en sistem brez koristi za ta obseg.

## Kako se preveri

Docker Compose (repozitorij platform):

```shell
docker compose -f compose/compose.yaml exec catalog-db psql -U catalog -c '\dt tenant_avto.*'
docker compose -f compose/compose.yaml exec auction-db psql -U auction -c '\dt tenant_avto.*'
```

Profil `--profile demo` doda uporabnike, predmete v vseh stanjih in dražbe. V gruči isto prikaže
`kubectl exec -n rso catalog-db-0 -- psql -U catalog -c '\dt tenant_avto.*'`.

## Omejitve

Ena replika na bazo, brez samodejnega preklopa in brez varnostnih kopij. Za gručo z dvema vozliščema in študentskim
kreditom je to zavestna odločitev; v produkciji bi uporabili upravljano bazo (Azure Database for PostgreSQL).
