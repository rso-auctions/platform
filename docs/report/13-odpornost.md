# 13 Odpornost na napake

## Kje sistem potrebuje odpornost

Edini sinhroni klic med storitvami je klic iz auction-service v catalog-service, ko prodajalec razpiše dražbo
(`POST /auction/api/v1/auctions`). auction-service mora preveriti, da predmet obstaja, da je prodajalčev in da ga je
moderator odobril, preden zapiše dražbo. Če catalog-service ne odgovarja, mora auction-service ostati odziven: ne sme
čakati v nedogled, ne sme dodatno obremenjevati bolne storitve in mora uporabniku jasno povedati, kaj se je zgodilo.
Vsa ostala komunikacija med storitvama bo asinhrona prek NATS JetStream, kjer izpad ene strani samo zamakne
obdelavo.

## Kako je narejeno

Odjemalec je [`CatalogClient`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/clients/catalog/CatalogClient.java)
(gRPC, SmallRye Fault Tolerance). Mehanizmi od znotraj navzven:

| Mehanizem | Nastavitev | Zakaj |
| --- | --- | --- |
| Rok (deadline) | 1 s na poskus, poslan tudi strežniku | počasen odgovor ne sme zasesti niti; strežnik neha delati na klicu, na katerega nihče ne čaka več |
| Ponovni poskus (retry) | še 2 poskusa, 100 ms narazen (±50 ms), samo za napake, ki lahko minejo (`UNAVAILABLE`, rok, `INTERNAL` …); po 3 s nobenega novega poskusa | klic samo bere, zato je ponavljanje varno; manjkajoč predmet je odgovor in se ne ponavlja |
| Odklopnik (circuit breaker) | odpre se, ko je odpovedala vsaj polovica zadnjih 10 poskusov; po 10 s dva uspešna poskusna klica zapreta | bolna storitev ne dobi več prometa, klicatelji pa dobijo napako takoj namesto po čakanju |
| Nadomestni odziv (fallback) | vsaka začasna napaka catalog-service (statusi, ki se ponavljajo, in odprt odklopnik) postane `CatalogUnavailableException` | za aktualne podatke o predmetu ni varnega nadomestka (star posnetek bi lahko pustil dražbo neodobrenega predmeta), zato fallback hitro odpove z eno jasno napako |

Napaka, ki pomeni napačen klic (`INVALID_ARGUMENT`, na primer najemnik, ki ga catalog ne pozna, ker se seznama
najemnikov v konfiguraciji razlikujeta), ni začasna. Ne ponavlja se, odklopnik je ne šteje, uporabnik dobi `500`, v
dnevniku pa je zapisan vzrok, ki ga je treba popraviti v konfiguraciji.

REST plast začasno napako preslika v `503 Service Unavailable` s kodo `CATALOG_UNAVAILABLE` in glavo `Retry-After: 10`
([`ApiExceptionMappers`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/exceptions/mappers/ApiExceptionMappers.java)).
Uporabnik obdrži vnos in poskusi znova. V bazo se ne zapiše nič, ker auction-service najprej vpraša catalog in šele
nato v ločeni transakciji piše. Oddaljeni klic s ponovitvami zato nikoli ne drži povezave na bazo.

Dodatno:

- **Porazdelitev obremenitve.** gRPC drži eno dolgo HTTP/2 povezavo, zato bi navaden Kubernetes Service vse klice
  poslal istemu podu. Odjemalec uporablja Stork: prek DNS headless Servicea najde vse pode catalog-service in klice
  pošilja izmenično (round robin). Strežnik vsako povezavo zapre po največ 60 s, da odjemalec najde tudi nove pode.
- **Pravila, ki ne smejo popustiti ob sočasnosti.** Pravilo »največ ena odprta dražba na predmet« drži primarni ključ
  tabele `open_auctions`. Dve zahtevi hkrati za isti predmet nikoli ne ustvarita dveh dražb (test pošlje dve zahtevi
  hkrati). V catalog-service optimistično zaklepanje (`@Version` in eksplicitna verzija v zahtevi) prepreči, da bi
  dva moderatorja hkrati pregledala isti predmet.
- **Zdravje storitev.** Obe storitvi imata liveness in readiness (SmallRye Health), Kubernetes ju uporablja za
  ponovni zagon in za izločanje podov iz prometa. Ob ustavitvi storitev do 10 s dokonča zahteve v teku.

Nastavitve odpornosti se lahko spremenijo brez nove gradnje prek MicroProfile Config, npr.
`si.fri.rso.auctions.auction.clients.catalog.CatalogClient/getItemForAuction/CircuitBreaker/delay=30000`.

Ponovne poskuse ima tudi klic zunanje storitve za preverjanje fotografij. Ta teče v ozadju, zato ob izpadu nihče ne čaka
in ničesar ne zavrne ([9](09-zunanji-api.md)).

## Kako se preveri

**Avtomatski testi** (auction-service, `./mvnw test`). V testih teče lažni catalog-service v lastnem gRPC strežniku
testne aplikacije:

- `CatalogClientTest`: ponovitev po prehodni napaki, brez ponovitve za `NOT_FOUND`, rok pri počasnem odgovoru,
  odpiranje odklopnika;
- `AuctionSchedulingTest`:
  - izpad catalog-service vrne `503` z `Retry-After` po treh klicih in ne zapiše ničesar;
  - pri odprtem odklopniku je odgovor `503` brez klica catalog-service;
  - od dveh sočasnih razpisov istega predmeta uspe natanko eden.

**Demo v živo** (Docker Compose, prijavljen prodajalec z žetonom):

1. Razpis odobrenega predmeta vrne `201 Created`.
2. `docker compose -f compose/compose.yaml stop catalog-service`.
3. Razpis vrne `503 CATALOG_UNAVAILABLE`. V dnevniku auction-service so trije neuspeli poskusi. Takoj po ustavitvi
   je bil vzrok `Connection refused`. Ko Stork osveži DNS (vsakih 10 s), lahko piše tudi, da ni nobenega primerka
   storitve.
4. Po nekaj takih zahtevah se odklopnik odpre. Odgovor `503` pride v približno 20 ms, brez klica catalog-service.
5. `docker compose -f compose/compose.yaml start catalog-service`. Po 10 s odklopnik spusti poskusne klice, nato se
   zapre in razpis spet uspe.

To zaporedje je bilo izvedeno 16. 12. 2026. Rezultati: 201, ponovni razpis 409, nato po ustavitvi 503, pri odprtem
odklopniku 503 v 0,02 s.
