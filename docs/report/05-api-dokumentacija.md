# 5 Dokumentacija API

## Kako je narejeno

Obe storitvi objavita dokument **OpenAPI** in **Swagger UI**, ki nastaneta iz kode (SmallRye OpenAPI):

| | catalog-service | auction-service |
| --- | --- | --- |
| Swagger UI | `/catalog/q/swagger-ui` | `/auction/q/swagger-ui` |
| OpenAPI | `/catalog/q/openapi` | `/auction/q/openapi` |
| GraphQL shema | `/catalog/graphql/schema.graphql` | – |

Poti veljajo na naslovu najemnika, v Docker Compose na primer `http://avto.auctions.localhost:8000`. Gateway pusti od
Quarkusovih pomožnih poti skozi samo ti dve, ostale vrnejo `404`.

**Opis je ločen od kode.** Vsak REST vir je razdeljen na vmesnik z opisom
([`AuctionApiSpec`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/api/specs/AuctionApiSpec.java),
[`ItemApiSpec`](https://github.com/rso-auctions/catalog-service/blob/dev/src/main/java/si/fri/rso/auctions/catalog/api/specs/ItemApiSpec.java))
in razred z izvedbo. Vmesnik je pogodba: poti, opisi, vsi možni odgovori. Izvedba ostane kratka, dokument pa ne more
zaostati za potmi in tipi, ker nastane iz istih razredov, ki jih uporablja koda.

Dokument za vsako operacijo pove:

- **zahtevo in odgovor** s tipi, obveznimi polji, omejitvami (`@NotNull`, `@DecimalMin`, `@Digits` se prenesejo v
  shemo) in primeri vrednosti;
- **vse napake** s kodami, na primer pri ponudbi `409` z `AUCTION_NOT_ACTIVE`, `BID_TOO_LOW` ali `BID_CONFLICT`;
- **glavo najemnika** `X-Tenant-Id`, ki jo filter doda vsem potem `/api/...`;
- **avtentikacijo**: operacije, ki potrebujejo prijavo, imajo shemo `bearer`, zato jih je v Swagger UI mogoče poskusiti z
  žetonom.

Vse napake imajo isto obliko, `code` za program in `message` za človeka:

```json
{ "code": "BID_TOO_LOW", "message": "The bid must be at least 1510.00." }
```

**Primer:** ponudba na dražbi.

```http
POST /auction/api/v1/auctions/0b6f3c1e-6a8e-4a51-9a52-2f3d9a8f1c11/bids
Authorization: Bearer …
Content-Type: application/json

{ "maxAmount": 2500.00 }
```

```json
{
  "auctionId": "0b6f3c1e-6a8e-4a51-9a52-2f3d9a8f1c11", "leading": true, "maxAmount": 2500.00,
  "currentPrice": 1860.00, "minimumNextBid": 1870.00, "bidCount": 7, "reserve": "NOT_MET",
  "endsAt": "2026-12-27T18:01:30Z"
}
```

Druga vmesnika sta opisana tam, kjer nastaneta: GraphQL ima shemo z opisi polj, gRPC pa `.proto` s komentarji v
repozitoriju [contracts](https://github.com/rso-auctions/contracts) (poglavje [17](17-graphql-grpc.md)).

## Kako se preveri

```shell
curl http://avto.auctions.localhost:8000/auction/q/openapi
```

Test `HealthEndpointTest` v obeh storitvah preveri, da se dokument streže. Za prikaz odprite Swagger UI, izberite
`GET /auction/api/v1/auctions` in *Try it out*.

## Odločitve

- **Iz kode in ne vnaprej napisan YAML.** Ob enem razvijalcu je pomembneje, da dokument vedno ustreza kodi. Slabost je,
  da vmesnik ne more dobiti opisa, preden obstaja vsaj Java vmesnik.
- **OpenAPI in ne zbirka Postman.** Dokument je hkrati berljiv za stroje, Postman in Bruno pa ga znata uvoziti.
