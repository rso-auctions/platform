# 19 Centralizirano beleženje

## Zakaj na enem mestu

Prodajalec sporoči, da ni mogel razpisati dražbe. Njegova zahteva je šla skozi prehod, auction-service in catalog-service,
vsak od njih pa teče v več podih. Brez skupnega mesta bi morali dnevnike odpirati pod za podom, dnevnik izbrisanega poda
pa bi bil že izgubljen.

Zato vse dnevnike zbiramo v sistemu **Loki**. Po njih iščemo v Grafani, kjer so tudi metrike (poglavje
[20](20-metrike.md)).

```mermaid
flowchart LR
    S[auction-service<br>catalog-service] -- JSON --> A[Alloy]
    E[prehod Envoy] -- JSON --> A
    O[Keycloak, NATS,<br>baze] -- besedilo --> A
    A --> L[(Loki)]
    L -- LogQL --> G[Grafana<br>plošča Dnevniki]
    G -- opozorilo --> D[Discord<br>lokalno Mailpit]
```

Aplikacije o tem ne vedo ničesar: vsaka samo piše na standardni izhod. **Alloy** dnevnike prebere in jih pošlje v Loki.
Če se Loki ustavi, aplikacije delajo naprej.

Zahteva kot primer navaja ELK Stack in Fluentd. Loki in Alloy imata isti vlogi (Elasticsearch in Logstash oziroma
Fluentd). Izbrali smo ju, ker Loki indeksira le oznake in ne celotnega besedila. Na preizkusni gruči z
eno storitvijo in bazo je zato porabil približno 110 MB pomnilnika.

## Pot ene zahteve

Prodajalčeva zahteva dobi na prehodu svojo oznako, `X-Request-Id`. Ta potuje z njo naprej:

1. **Prehod** oznako ustvari, tudi če jo je odjemalec poslal sam, in zapiše vrstico o zahtevi.
2. **auction-service** oznako doda vsaki vrstici, ki jo zapiše med obdelavo.
3. **catalog-service** jo dobi s klicem gRPC in naredi enako.
4. **Odgovor** storitve jo vrne odjemalcu v glavi.

Ko poznamo oznako, eno iskanje vrne vse vrstice te zahteve iz vseh treh sistemov:

```logql
{service=~".+"} |= "a1690104-3ae9-4d38-bc11-cf0536577a4a"
```

Vrstica naše storitve je objekt JSON. Skrajšan primer, ko katalog ne dela:

```json
{
  "timestamp": "2026-12-25T12:40:29.773Z",
  "service": "auction-service",
  "level": "WARN",
  "loggerName": "si.fri.rso.auctions.auction.clients.catalog.CatalogClient",
  "message": "catalog-service is not called: circuit breaker open",
  "mdc": { "tenant": "avto", "requestId": "423301ef-b93e-4a02-8839-3b8bd3ede603" }
}
```

Na sliki je iskanje po oznaki zahteve, ko ne dela baza kataloga. Zgoraj so klici kataloga, spodaj zahteva na prehodu:

![Pot ene zahteve na plošči Dnevniki](img/19-pot-zahteve.png)

Storitev, raven in najemnik so v Lokiju **oznake**, zato lahko hitro izberemo na primer vse napake enega najemnika.
Oznaka zahteve to ni: vsaka nova kombinacija oznak je za Loki nov tok podatkov, oznaka zahteve pa je vsakič druga.

Koda: `LogContext` in `RequestIdFilter` v paketu `logging` obeh storitev,
[`CatalogClient`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/clients/catalog/CatalogClient.java)
za prenos oznake v gRPC.

## Opozorila

Grafana vsako minuto preveri, ali se je v dnevnikih pojavil eden od teh vzorcev:

| Opozorilo | Kaj išče | Zakaj je pomembno |
| --- | --- | --- |
| Storitvi je zmanjkalo pomnilnika | `OutOfMemoryError` | storitev se je ugasnila; to se je zgodilo pri obremenitvenem testu |
| Dogodek je zavržen | katalog ne more prebrati dogodka | dogodek ne bo poslan znova, stanje predmeta je lahko napačno |
| Katalog se ne odziva | odprt odklopnik (circuit breaker) | novih dražb ni mogoče razpisati |
| Dogodki ne pridejo v NATS | auction-service vsaj 2 minuti ne more objavljati | katalog zaostaja za dražbami |
| Veliko napak v dnevniku | več kot 10 napak v 5 minutah | nekaj, česar nismo predvideli |
| Veliko neuspelih prijav | več kot 20 v 5 minutah | morda kdo ugiba gesla |

Vsako opozorilo pove tudi, kaj to pomeni za uporabnike in kje začeti iskati. V gruči gre v kanal na Discordu, lokalno
pa v poštni predal Mailpit, ki sporočil ne pošilja nikamor.

Pravila so v datoteki [`monitoring/alerting/rules.yaml`](../../monitoring/alerting/rules.yaml), ki je ista lokalno in v
gruči.

Vsako opozorilo smo preizkusili lokalno:

| Kaj smo naredili | Kaj se je sprožilo |
| --- | --- |
| ustavili catalog-service in 8-krat poskusili razpisati dražbo | Katalog se ne odziva |
| ustavili NATS in oddali ponudbo | Dogodki ne pridejo v NATS |
| v NATS poslali dogodek, ki ni JSON | Dogodek je zavržen |
| 25-krat poslali napačno geslo | Veliko neuspelih prijav |
| v Loki poslali vrstico `OutOfMemoryError` | Storitvi je zmanjkalo pomnilnika |
| ustavili bazo kataloga in 12-krat poskusili razpisati dražbo | Veliko napak v dnevniku |

## Varnost

- Prehod zapiše pot zahteve brez poizvedbenega dela, ker so tam lahko kode za prijavo.
- Oznako zahteve sprejmemo le, če je iz črk, številk in vezajev. Sicer bi lahko kdo z njo v dnevnik podtaknil lažno
  vsebino.
- Alloy sme v gruči brati samo pode in njihove dnevnike, skrivnosti pa ne.
- Loki, Alloy in Grafana od zunaj niso dostopni.
- Keycloak ob neuspeli prijavi zapiše naslov IP in uporabniško ime, zato dnevnike hranimo le 7 dni (lokalno 2 dni).

## Kako preveriti

Lokalno, ko teče Docker Compose:

```shell
cd compose
docker compose --profile monitoring up -d
docker compose stop catalog-service      # nato v aplikaciji vsaj štirikrat poskusi razpisati dražbo
docker compose start catalog-service
```

V približno minuti pride opozorilo *Katalog se ne odziva* v <http://localhost:8025>. Vrstice so na plošči *Dnevniki* v
Grafani, <http://localhost:3000>.

V gruči se Loki in Alloy namestita iz uradnih Helm chartov ([`values/loki.yaml`](../../values/loki.yaml),
[`values/alloy.yaml`](../../values/alloy.yaml)). Nameščena sta tudi
na AKS, kjer so v Lokiju dnevniki storitev, baz, NATS-a, Keycloaka in gatewaya (poglavje [8](08-oblak.md)).

## Omejitve

- Loki teče v enem izvodu z enim diskom. Če se ustavi za dalj časa, v dnevnikih ostane luknja.
- Če se ustavi Alloy, opozoril ni, saj je tišina videti enako kot delovanje brez napak.
- Če pod zaradi pomnilnika ustavi Kubernetes in ne JVM, v dnevniku ni vrstice in opozorila ni.
- Pravila iščejo besedilo vrstice. Kdor v storitvi spremeni tako vrstico, mora popraviti tudi pravilo.
