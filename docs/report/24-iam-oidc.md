# 24 IAM, OAuth2 in OIDC

## Kdo je uporabnik in kaj sme

Za uporabnike skrbi **Keycloak**. Aplikacija gesel nikoli ne vidi: prijava je na Keycloakovi strani, aplikacija dobi samo
podpisano potrdilo, **žeton**.

Pri tem sodelujeta dva standarda:

- **OpenID Connect** odgovori na vprašanje, *kdo* je uporabnik.
- **OAuth 2.0** odgovori na vprašanje, *kaj* sme aplikacija v njegovem imenu. Žeton za dostop spremlja
  klice REST prijavljenega uporabnika. Javni katalog (GraphQL) in cena v živo ga ne potrebujeta.

## Pot prijave

```mermaid
sequenceDiagram
    participant B as Brskalnik (auction-web)
    participant K as Keycloak
    participant G as Gateway
    participant A as auction-service
    B->>K: 1. na prijavo, z izzivom PKCE
    K->>B: 2. nazaj z enkratno kodo
    B->>K: 3. koda in dokaz PKCE
    K->>B: 4. žeton ID, žeton za dostop (5 minut), žeton za osvežitev
    B->>G: 5. ponudba, Authorization: Bearer …
    G->>G: 6. podpis, izdajatelj, občinstvo, rok, najemnik
    G->>A: 7. zahteva z žetonom
    A->>A: 8. žeton in najemnik še enkrat, nato vloga
```

**Zakaj koda in ne kar žeton.** Naslov v brskalniku ostane v zgodovini. Koda v njem velja samo enkrat in samo skupaj z
dokazom **PKCE**, ki ga ima le brskalnik, ki je prijavo začel. Ukradena koda je zato neuporabna. Aplikacija v brskalniku
ne more skriti gesla, zato ga tudi nima (javni odjemalec).

**Zakaj Keycloaka ne vprašamo ob vsaki zahtevi.** Žeton je podpisan. Gateway in storitvi si Keycloakove javne ključe
shranijo in podpis preverijo sami. Če Keycloak za kratek čas ne dela, lahko prijavljeni uporabniki delajo naprej, dokler
jim ne poteče žeton, torej največ 5 minut. Slaba stran je, da tudi odvzem vloge začne veljati šele z naslednjim žetonom.

## Kaj aplikacija izve o uporabniku

Za prijavo aplikacija uporabi OpenID Connect: ob njej Keycloak poleg žetona za dostop vrne **žeton ID**, ki potrjuje, kdo
se je prijavil. Ime, e-pošto, hišo in vloge aplikacija prebere iz podatkov v žetonu za dostop in jih pokaže na strani
*Moj račun* (`/racun`). Po vlogah prilagodi tudi meni.

Kdor ima pri Keycloaku že odprto sejo, je ob obisku prijavljen brez ponovnega vnosa gesla. Odjava konča sejo tudi v
Keycloaku.

## Kaj je v žetonu

Skrajšan žeton demo uporabnika iz hiše `avto`:

```json
{
  "iss": "http://auctions.localhost:8000/auth/realms/rso-auctions",
  "aud": "rso-api",
  "azp": "auction-web",
  "tenant": "avto",
  "realm_access": { "roles": ["seller", "bidder"] }
}
```

- `aud` pove, da je žeton namenjen našim API-jem. Žeton, izdan za kaj drugega, ne velja.
- `tenant` je dražbena hiša uporabnika. Določi jo skrbnik in uporabnik je ne more spremeniti.
- `roles` so vloge.

## Vloge

| Vloga | Kaj sme |
| --- | --- |
| brez prijave | gledati katalog, dražbe in ceno v živo |
| `bidder` | licitirati, videti svoje ponudbe |
| `seller` | oddati predmet in zanj razpisati dražbo |
| `moderator` | odobriti ali zavrniti predmete drugih |
| `tenant-admin` | znova zgraditi bralne modele svoje hiše |

Vsak nov uporabnik dobi vlogi `bidder` in `seller`, saj lahko v hiši vsak kupuje in prodaja. Vlogi `moderator` in
`tenant-admin` dodeli skrbnik v Keycloaku.

Vloga je zapisana ob končni točki (`@RolesAllowed`). Kar je odvisno od podatkov, preveri poslovna logika:
prodajalec ne sme licitirati na svoji dražbi, moderator pa ne odobriti svojega predmeta.

Vmesnik skrije dejanja, ki jih uporabnik ne sme narediti, a to je samo prijaznost. Gateway preveri žeton in najemnika, o
vlogi pa odloči storitev.

## Več najemnikov v enem Keycloaku

Vsi najemniki so v enem realmu, ločuje jih `tenant` v žetonu ([10](10-vec-najemnikov.md)). Gateway ga primerja z naslovom strani, storitev pa še
enkrat z najemnikom zahteve. Uporabnik hiše `tech` z veljavnim žetonom na naslovu `avto` dobi `403`.

En realm na najemnika bi jih ločil bolj, vendar bi vsak nov najemnik pomenil nov realm, novega odjemalca in nove ključe v
gatewayu in storitvah.

## Zaščita računov

- Po 10 napačnih geslih Keycloak račun začasno zaklene. Gateway v gruči dovoli 30 poskusov na minuto z istega naslova (na
  Docker Compose te omejitve ni).
- Veliko neuspelih prijav sproži opozorilo ([19](19-belezenje.md)).
- Žeton za osvežitev se ob vsaki uporabi zamenja. Seja brez dejavnosti poteče po 30 minutah.
- Skrbniška konzola od zunaj ni dostopna.
- Žetoni so v brskalniku samo v pomnilniku strani, ne v `localStorage`.

## Kako smo preverili

25. 12. 2026 na Docker Compose, z demo uporabniki:

| Klic | Kdo | Odgovor |
| --- | --- | --- |
| seznam dražb | brez prijave | `200` |
| moje ponudbe | brez prijave | `401` |
| moje ponudbe | kupec | `200` |
| moje ponudbe na `avto` | kupec hiše `tech` | `403` |
| moje ponudbe | spremenjen žeton | `401` |
| predmeti za pregled | kupec | `403` |
| predmeti za pregled | moderator | `200` |
| gradnja bralnih modelov | prodajalec | `403` |

Nato smo kupcu v Keycloaku dodelili vlogo `moderator`. Isti klic za predmete v pregledu je z novim žetonom vrnil `200`, po
odvzemu vloge pa spet `403`.

Preizkus se da ponoviti iz mape `platform`:

1. `docker compose -f compose/compose.yaml up -d --wait`, nato
   `docker compose -f compose/compose.yaml --profile demo up demo-users demo-items`.
2. Na <http://avto.auctions.localhost:8000> se prijavi kot `avto-kupec` (geslo je v `compose/demo/users.sh`) in odpri
   *Moj račun*, kjer so ime, hiša in vloge.
3. V skrbniški konzoli <http://localhost:8180/auth/admin> uporabniku dodeli vlogo `moderator`.
4. Po ponovni prijavi je nova vloga vidna na *Moj račun*.

Realm je v repozitoriju
([`rso-auctions-realm.json`](../../helm/keycloak/files/rso-auctions-realm.json)), zato ima vsaka nova namestitev iste
vloge, odjemalca in pravila za gesla. Preverjanje na gatewayu je v poglavju [23](23-api-gateway.md).

## Omejitve

- Keycloak teče v eni repliki. Med njegovim ponovnim zagonom se nihče ne more na novo prijaviti, prijavljenim pa
  se žeton ne osveži. Seje so v bazi, zato ponovni zagon nikogar ne odjavi.
- Uporabnike ustvari skrbnik, samostojne registracije ni. Hiša mora vedeti, kdo licitira.
- Sprememba datoteke realma velja za novo namestitev. V obstoječi jo je treba narediti še v konzoli ali
  z ukazom `kcadm.sh`.
