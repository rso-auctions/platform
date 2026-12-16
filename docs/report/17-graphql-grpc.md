# 17 GraphQL in gRPC

Projekt uporablja oba protokola, vsakega tam, kjer ima pred REST jasno prednost.

## GraphQL: javni katalog

**Kje in zakaj.** Brskanje po katalogu (`/catalog/graphql` v catalog-service) je branje z veliko kombinacijami:
iskanje po naslovu, filter po kategoriji in stanju, strani. Različni zasloni potrebujejo različna polja. Seznam
potrebuje naslov, kategorijo in stanje, stran predmeta pa še opis. Z GraphQL odjemalec v eni zahtevi dobi točno to,
kar potrebuje, brez posebnega REST končnega točke za vsak zaslon. Pisanje (oglas, moderacija) ostane REST, ker so to
ukazi s pravili in kodami napak.

**Shema** (SmallRye GraphQL, koda v
[`CatalogGraphQlApi`](https://github.com/rso-auctions/catalog-service/blob/dev/src/main/java/si/fri/rso/auctions/catalog/api/graphql/CatalogGraphQlApi.java)):

```graphql
items(categoryCode: String, search: String, statuses: [PublicItemStatus!], page: Int, size: Int): CatalogItemPage!
item(id: ID!): CatalogItem
categories: [Category!]!
```

- **Samo javni podatki.** Tip `CatalogItem` je ločen od REST tipa `Item` in nima polj, kot so prodajalec, razlog
  zavrnitve ali verzija. Osnutek, predmet v pregledu ali predmet drugega najemnika vrne `null`, ne napake, zato
  napadalec ne izve, ali id obstaja.
- **Najemnik.** GraphQL ni JAX-RS, zato REST filtri ne veljajo. CDI interceptor `@GraphQlTenant` prebere
  `X-Tenant-Id` in preveri ujemanje z žetonom. Napake vrača s kodami `TENANT_MISSING`, `TENANT_UNKNOWN` in
  `TENANT_MISMATCH` v `extensions.code`.
- **Zaščita pred zlorabo.** Javni GraphQL omogoča drage poizvedbe, na primer 40 aliasov istega polja v eni zahtevi.
  Omejitve: zahtevnost 60, globina 5, 1000 žetonov na poizvedbo, velikost strani največ 100, stran največ 10 000.
  Poizvedbe GET so izklopljene.
- **Učinkovitost.** Seznam bere indeks `(status, reviewed_at desc)`. Iskanje uporablja `like` z ubežnimi znaki, tako
  da `%` in `_` v iskalnem nizu ne delujeta kot nadomestna znaka.

**Odjemalec.** Angular stran `/katalog` in stran predmeta
([`catalog.api.ts`](https://github.com/rso-auctions/auction-web/blob/dev/src/app/features/catalog/catalog.api.ts))
pošiljata poizvedbe s spremenljivkami. Napake GraphQL (HTTP 200 s seznamom `errors`) spremenita v neuspešen vir, zato
stran pokaže enako sporočilo kot ob izpadu storitve.

**Preverjanje.** `CatalogGraphQlApiTest` (18 testov):
- vrstni red, filtri in ubežni znaki;
- strani, tudi prazna stran za koncem;
- prekoračitev omejitev, vključno s 40 aliasi;
- najemniki in skrita polja.

Na compose se preveri z `curl` na `http://avto.auctions.localhost:8000/catalog/graphql` ali v aplikaciji na
`/katalog`.

## gRPC: med storitvama

**Kje in zakaj.** Ko prodajalec razpiše dražbo, mora auction-service sinhrono preveriti predmet v catalog-service.
To je notranji klic med storitvama, ki se zgodi pogosto, z majhnim sporočilom in strogo pogodbo. gRPC da tipiziran
odjemalec in strežnik iz iste `.proto` datoteke, binarni prenos prek HTTP/2 in roke (deadline), ki jih strežnik
spoštuje.

**Pogodba** je v repozitoriju
[contracts](https://github.com/rso-auctions/contracts/blob/main/src/main/proto/rso/auctions/catalog/v1/catalog_service.proto),
ki ga obe storitvi uporabljata kot Maven odvisnost. Stube generira quarkus-grpc.

```proto
service CatalogService {
  rpc GetItemForAuction(GetItemForAuctionRequest) returns (GetItemForAuctionResponse);
}
```

Odgovor vsebuje lastnika, naslov, kategorijo, stanje in sličico predmeta. Klic samo bere in ničesar ne rezervira, da
ni porazdeljene transakcije. Pravilo »ena odprta dražba na predmet« drži auction-service v svoji bazi, catalog pa za
dražbo izve iz dogodka `AuctionScheduled` prek NATS.

- **Strežnik** (catalog-service, vrata 9000):
  [`CatalogGrpcService`](https://github.com/rso-auctions/catalog-service/blob/dev/src/main/java/si/fri/rso/auctions/catalog/api/grpc/CatalogGrpcService.java).
  Najemnika prebere iz metapodatka `x-tenant-id` z interceptorjem. Napake preslika v statuse gRPC: `NOT_FOUND` (ni
  predmeta), `INVALID_ARGUMENT` (napačen id ali najemnik), `UNAVAILABLE` (baza ni dosegljiva) in `INTERNAL`.
- **Odjemalec** (auction-service): `CatalogClient`. Uporablja Stork in round robin prek headless Servicea, rok 1 s,
  retry, circuit breaker in fallback (glej [13 Odpornost](13-odpornost.md)).
- **Uporaba:** `POST /auction/api/v1/auctions`. Prodajalčev odobren predmet dobi dražbo; tuj predmet vrne `403`,
  neodobren `409`, neznan `404`, nedosegljiv catalog pa `503`.

**Preverjanje.**
- auction-service:
  - `CatalogClientTest`, `CatalogClientStorkTest` in `AuctionSchedulingTest` z lažnim catalog-service v testnem
    gRPC strežniku;
  - `CatalogClientStorkTest` preveri, da klic gre skozi Stork (statični seznam strežnikov). Porazdelitev po podih
    na AKS se pokaže v dnevnikih catalog-service.
- catalog-service: `CatalogGrpcServiceTest`, `GrpcErrorsTest` (preslikava napak v statuse) in `GrpcHealthTest`.
- Na compose: razpis dražbe za demo predmet `Kolo Rog Ljubljana, retro` je vrnil `201`. auction-service je predmet
  dobil prek gRPC iz pravega catalog-service (16. 12. 2026).
