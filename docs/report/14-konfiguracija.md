# 14 Upravljanje konfiguracije

## Viri konfiguracije

Storitvi (Quarkus) bereta konfiguracijo iz več virov. Kasnejši vir povozi prejšnjega:

| Vir | Kje | Kdaj začne veljati |
| --- | --- | --- |
| `application.properties` | v sliki ([auction-service](https://github.com/rso-auctions/auction-service/blob/dev/src/main/resources/application.properties)) | nova gradnja |
| profil (`%dev.`, `%test.`) | ista datoteka, samo v razvojnem načinu in testih | nova gradnja |
| okoljske spremenljivke | v gruči glavni ConfigMap (`envFrom`) in Secreti z geslom baze, ključem shrambe in ključem za preverjanje fotografij | ponovni zagon; pod ima v anotaciji kontrolno vsoto ConfigMapa, zato `helm upgrade` sam zamenja pode |
| datoteka s pravili | v gruči ConfigMap `auction-service-rules`, priklopljen kot mapa | **brez ponovnega zagona**, v približno 1–1,5 minute |

Okolja se razlikujejo samo po vrednostih Helm (`values-dev.yaml` za kind, `values-prod.yaml` za AKS,
`values-tenant-premium.yaml` za premium najemnika). Slika je povsod ista. Gesla niso v repozitoriju: v gruči so v
Secretih. Tiste z gesli baz ustvari platform, `photos-storage` s ključem shrambe in `content-safety` s ključem za
preverjanje fotografij pa se ustvarita ročno iz izpisa Terraforma. Po spremembi Secreta je treba pode zagnati znova.

Vsi parametri so v tabeli v README storitve, z namenom, privzeto vrednostjo in časom, ko se lahko spremenijo
([auction-service, Configuration](https://github.com/rso-auctions/auction-service#configuration),
[catalog-service, Configuration](https://github.com/rso-auctions/catalog-service#configuration)).

## Spremembe brez ponovnega zagona

Nekatere odločitve mora operater spremeniti takoj in za vsakega najemnika posebej, brez novega deploya:
- koliko časa sme trajati dražba in kako daleč vnaprej se sme začeti;
- **zastavica funkcije** `scheduling`: ali smejo prodajalci sploh razpisovati dražbe (na primer začasna ustavitev
  za enega najemnika);
- tabela korakov ponudb (najmanjše povišanje glede na trenutno ceno);
- koliko aplikacija beleži (log level paketa `si.fri.rso`). Podpaket, ki ima v konfiguraciji svojo raven, jo
  obdrži.

Te vrednosti so v datoteki YAML, ki jo
[`RulesRegistry`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/rules/RulesRegistry.java)
prebere ob zagonu in nato vsakih 10 s:

```yaml
logLevel: DEBUG
defaults:                    # vsi najemniki
  maxDuration: 14d
tenants:
  tech:                      # samo ta najemnik
    maxDuration: 7d
    scheduling: false        # nove dražbe: 409 SCHEDULING_DISABLED
```

**Zakaj 409 in ne 503.** Ustavljen razpis je namerno stanje najemnika, ne napaka storitve. 503 bi odjemalci in
prehodi ponavljali, opozorila pa bi ga šteli kot izpad.

**Pravila nalaganja:**
- Manjkajoč ključ obdrži vrednost iz `application.properties`.
- Spremenjena datoteka se naloži v celoti in se zapiše v dnevnik z verzijo (začetek SHA-256 vsebine).
- **Napačna datoteka se zavrne,** zadnja dobra pravila pa ostanejo v veljavi. Napačna je, če:
  - je ni mogoče razčleniti;
  - ima neznan ključ ali najemnika;
  - ima podvojen ključ;
  - je nesmiselna (najkrajše trajanje daljše od najdaljšega, koraki niso naraščajoči, več kot dve decimalki,
    neznan log level).

  Storitev se zaradi napačnega urejanja nikoli ne ustavi, tudi ob zagonu ne: vsaka napaka pri branju se zapiše in
  zavrne. Neodvisni pregled je našel tri vrste datotek, ki so prej vrgle nepričakovano izjemo, in vse so zdaj med
  testi.
- Datoteka s samimi komentarji ali brez datoteke pomeni brez sprememb.

Razpis dražbe vsakič vpraša za trenutna pravila najemnika. `GET /auction/api/v1/rules` (javno, za vsakega najemnika)
vrne pravila v veljavi z verzijo, zato odjemalec ali operater vidi, kdaj je sprememba prispela. Spletna aplikacija
lahko meje pokaže že v obrazcu.

**Zakaj ConfigMap kot mapa in branje na nekaj sekund.**
- **Mapa, ne `subPath`:** kubelet spremenjen ConfigMap v delujoči pod prenese samo, če je priklopljen kot mapa. Pri
  priklopu prek `subPath` ostane stara datoteka.
- **Branje, ne poslušanje:** Kubernetes datoteko zamenja z zamenjavo simbolne povezave, kar poslušalci datotečnega
  sistema pogosto zgrešijo. kubelet za prenos tako ali tako potrebuje do približno minute (privzeta perioda
  sinhronizacije in predpomnilnik), skupaj z 10 s branja torej 1–1,5 minute.
- **Brez zamenjave podov:** ta ConfigMap ni del kontrolne vsote poda. Zato `helm upgrade` z novimi `rules` ali
  `kubectl edit configmap auction-service-rules` spremeni pravila brez rollouta.

V Docker Compose je datoteka `compose/auction-rules/rules.yaml` v repozitoriju platform. Priklopljena je kot mapa,
zato se sprememba po shranjevanju pozna v 10 s.

## Preverjanje

- **Testi** ([`RulesRegistryTest`](https://github.com/rso-auctions/auction-service/blob/dev/src/test/java/si/fri/rso/auctions/auction/rules/RulesRegistryTest.java),
  20 testov):
  - privzeta pravila;
  - preglasitev za vse in za enega najemnika;
  - nespremenjena datoteka se ne nalaga znova;
  - štirinajst vrst napačnih datotek obdrži prejšnja pravila (tudi prazen korak, prazno trajanje, podvojen ključ,
    tri decimalke);
  - decimalni zneski ostanejo točni (`1000.00`, `0.5`);
  - datoteka s komentarji;
  - log level se spremeni in se vrne, ko datoteke ni več.

  V `AuctionSchedulingTest`:
  - razpis upošteva spremenjeno najdaljše trajanje najemnika;
  - izklopljen razpis vrne `409 SCHEDULING_DISABLED` brez klica v catalog;
  - `GET /rules` pokaže spremembo z novo verzijo.
- **Docker Compose** (16. 12. 2026), ves čas isti vsebnik (čas zagona se ni spremenil):

  | Korak | `GET /auction/api/v1/rules` na `tech.…` |
  | --- | --- |
  | začetek (datoteka s komentarji) | `PT336H`, razpis vklopljen |
  | `tech: maxDuration 7d, scheduling false`, po 10 s | `PT168H`, razpis izklopljen, nova verzija; `avto` nespremenjen |
  | datoteka s tipkarsko napako (`maxDuraton`) | nespremenjeno, v dnevniku `refused: Unrecognized field "maxDuraton"` |
  | prvotna datoteka | spet `PT336H`, razpis vklopljen |
