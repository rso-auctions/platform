# 1 Repozitorij

Projekt je v GitHub organizaciji [rso-auctions](https://github.com/rso-auctions), en repozitorij na enoto, ki se
gradi in namešča samostojno:

| Repozitorij | Vsebina |
| --- | --- |
| [catalog-service](https://github.com/rso-auctions/catalog-service) | mikrostoritev kataloga: predmeti, moderacija, iskanje |
| [auction-service](https://github.com/rso-auctions/auction-service) | mikrostoritev dražb: razpis, licitiranje, pravila |
| [auction-web](https://github.com/rso-auctions/auction-web) | grafični vmesnik (Angular) |
| [thumbnail-function](https://github.com/rso-auctions/thumbnail-function) | funkcija Azure, ki iz fotografij naredi manjše slike |
| [contracts](https://github.com/rso-auctions/contracts) | pogodba gRPC (`.proto`), objavljena kot verzioniran paket |
| [platform](https://github.com/rso-auctions/platform) | skupna infrastruktura (baze, NATS, Keycloak, gateway), Docker Compose in to poročilo |

**Zakaj ločeni repozitoriji in ne monorepo.** Vsaka storitev ima svoj cevovod in svojo verzijo, zato sprememba v
katalogu ne gradi in ne namešča dražb. Storitvi si ne moreta deliti kode mimogrede; kar si delita, je zapisano v
`contracts` in ima verzijo. Cena je nekaj ponovljene kode (na primer razreševanje najemnika), ki je v obeh storitvah
enaka.

**Veje.** Strategija je opisana v README vsakega repozitorija:

- `dev` je veja za vsakdanji razvoj. Vsak potisk sproži gradnjo in teste, storitvi in vmesnik objavijo tudi sliko.
- `main` je produkcija. Vanjo gre `dev` ob mejnikih, vsaka sprememba pa sproži namestitev na AKS (poglavje
  [6](06-ci-cd.md)).

Commiti so majhni, en smiseln korak na commit, skupaj z dokumentacijo in testi tega koraka. Ločenih vej za
funkcionalnosti ni, ker na projektu dela ena oseba in bi samo podvojile delo. Pregled kode nadomesti neodvisni pregled vsake spremembe pred commitom.

**README** vsakega repozitorija vsebuje opis, zahteve, lokalni zagon, teste, namestitev, konfiguracijo, strukturo
projekta in strategijo vej.

**Kako se preveri:** `git clone https://github.com/rso-auctions/catalog-service`, nato navodila v README. Vsi
repozitoriji so javni.
