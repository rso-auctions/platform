# 18 Sporočilni sistem (NATS JetStream)

## Kaj in zakaj

Storitvi se pogovarjata na dva načina:

| Način | Kdaj | Primer |
| --- | --- | --- |
| sinhrono, gRPC (poglavje 17) | odgovor je potreben takoj, sicer zahteve ni mogoče obdelati | auction-service pred razpisom vpraša catalog, ali je predmet odobren in prodajalčev |
| asinhrono, NATS JetStream | druga storitev mora izvedeti za spremembo, uporabnik pa ne čaka nanjo | ko je dražba razpisana, catalog predmet premakne v `IN_AUCTION` |

Asinhrona pot pomeni, da razpis dražbe ne odpove, če catalog-service ali NATS v tistem trenutku ne delata.
Sprememba pride kasneje, ko se vrneta (eventual consistency).

NATS JetStream teče v gruči kot en strežnik z diskom (repozitorij platform, `values/nats.yaml`). Dogodki so v
toku (stream) `AUCTIONS` s subjecti `auction.<najemnik>.<tip>`, na primer `auction.avto.AuctionScheduled`.

## Objava: transakcijski outbox

auction-service vsak dogodek najprej zapiše v svoj dnevnik dogodkov (`auction_events`, event sourcing) v isti
transakciji kot spremembo. Ta dnevnik je hkrati **outbox**, zato se dogodek ne more izgubiti in ne more biti
objavljen za spremembo, ki se je razveljavila.
[`EventRelay`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/messaging/EventRelay.java)
vsako sekundo za vsakega najemnika v eni transakciji:

1. vzame ključavnico najemnika (PostgreSQL advisory lock do konca transakcije). Dogodke enega najemnika objavlja ena
   replika naenkrat, od najstarejšega naprej, zato dogodki iste dražbe ne prehitevajo drug drugega. Druga replika
   tega najemnika v tem krogu preskoči;
2. prebere najstarejše neobjavljene dogodke (`published_at is null`, največ 20);
3. vsakega objavi in počaka na potrditev JetStreama, z ID-jem dogodka kot `Nats-Msg-Id`;
4. potrjenim nastavi `published_at`. Ob prvi napaki se ustavi, ostali počakajo na naslednji krog. Napaka enega
   najemnika ne ustavi ostalih.

**Zakaj `published_at` in ne zadnja objavljena pozicija.** `position` je vrstni red vstavljanja, ne vrstni red
potrditve transakcij. Transakcija, ki se je začela prej, se lahko potrdi kasneje. Relay, ki bi si zapomnil samo
zadnjo pozicijo, bi tak dogodek preskočil. Delni indeks `where published_at is null` ohranja iskanje majhno.

**Dostava vsaj enkrat.** Če relay pade med objavo in oznako, dogodek objavi znova. JetStream ponovitev z istim
`Nats-Msg-Id` znotraj okna dveh minut zavrže, poznejšo ponovitev pa prenesejo idempotentni porabniki.

**Tok pripada storitvi, ki vanj piše.** auction-service ga ustvari ali posodobi pred prvo objavo
([`AuctionStream`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/messaging/AuctionStream.java)).
Je omejen, kot zahteva platforma: največ 7 dni in 512 MiB, najstarejša sporočila gredo prva. Vir resnice ostane
baza, tok mora pokriti samo čas, ko porabnik ne dela.

## Poraba: catalog-service

[`AuctionEventsConsumer`](https://github.com/rso-auctions/catalog-service/blob/dev/src/main/java/si/fri/rso/auctions/catalog/events/AuctionEventsConsumer.java)
bere tok s trajnim (durable) pull porabnikom. Dogodke, objavljene med izpadom, dobi, ko se vrne.

| Lastnost | Kako |
| --- | --- |
| idempotentnost | `AuctionScheduled` premakne `APPROVED` → `IN_AUCTION`. Predmet, ki je že `IN_AUCTION`, ostane, kot je. Medtem izbrisan predmet (ga ni več) ali kateri koli drug status: nič, zapis v dnevnik. |
| potrditev | šele po potrditvi transakcije v bazi. Padec vmes pomeni ponovno dostavo. |
| začasna napaka (baza ne dela) | ponovna dostava s pavzo, ki raste s številom poskusov (5 s krat poskus, največ 1 min), brez omejitve: zavržen dogodek bi pustil predmet v napačnem statusu za vedno. Vsak deseti poskus se zapiše kot napaka. |
| pokvarjen dogodek (ni JSON, ID ni UUID, najemnik, ki ga ta kopija ne streže, na primer po spremembi konfiguracije) | zavržen (`term`) in zapisan kot napaka. Ne blokira dogodkov za njim. |
| najemniki | filter subjectov vsebuje samo najemnike te kopije. Dogodek, pri katerem se najemnik v subjectu in vsebini ne ujemata, je zavržen. |
| premium kopija | svoje trajno ime `catalog-service-premium`. Kopije z istim imenom bi si delile sporočila in vsaka bi zavrgla dogodke najemnikov druge. |
| NATS ne dela | storitev se zažene in streže API, ker se povezava odpira v ozadju. Odjemalec se sam ponovno poveže, porabnik nastane, ko NATS odgovori in tok obstaja. Pull zahtevki potečejo po 10 s, zato porabnik po izpadu spet bere v ~15 s. |
| izbrisan porabnik | vsakih 30 s preveri, ali trajni porabnik obstaja, in ga po potrebi ustvari znova |

## Preverjanje

- **Testi z resničnim NATS** (Testcontainers, `nats:2.15.3-alpine` z JetStreamom, ista različica kot v gruči):
  - [`EventRelayTest`](https://github.com/rso-auctions/auction-service/blob/dev/src/test/java/si/fri/rso/auctions/auction/messaging/EventRelayTest.java),
    3 testi:
    - eno sporočilo na dogodek, z najemnikom v subjectu in ID-jem dogodka kot `Nats-Msg-Id`;
    - ponovna objava po "padcu" (`published_at` spet prazen) shrani sporočilo samo enkrat;
    - dogodki vseh najemnikov.
  - [`AuctionEventsConsumerTest`](https://github.com/rso-auctions/catalog-service/blob/dev/src/test/java/si/fri/rso/auctions/catalog/events/AuctionEventsConsumerTest.java),
    5 testov:
    - predmet gre v `IN_AUCTION`;
    - isti dogodek dvakrat ne spremeni ničesar več (verzija vrstice ostane);
    - predmet, ki ni več odobren, ostane;
    - pokvarjeni dogodki se zavržejo, naslednji pridejo;
    - dogodek drugega najemnika se ne dotakne tega.
- **Docker Compose** (16. 12. 2026), celoten sistem z Envoyjem in Keycloakom:

  | Korak | Rezultat |
  | --- | --- |
  | prodajalec ustvari predmet, moderator ga odobri, prodajalec razpiše dražbo | `201` |
  | catalog, 3 s kasneje | predmet `IN_AUCTION` |
  | druga dražba istega predmeta | `409` |
  | NATS ustavljen, nova dražba | `201`, dogodek čaka v bazi (`published_at is null`: 1) |
  | NATS spet teče | relay objavi v sekundi (neobjavljenih: 0), v dnevniku `Publishing events works again` |
  | catalog po izpadu NATS | sprva je porabnik bral šele po ~40 s (privzeti pull 30 s). S pullom 10 s je dogodek obdelan 12 s po vrnitvi NATS. |
  | obe storitvi zagnani, ko NATS ne teče | API vrača `200`, v dnevniku po eno sporočilo na izpad (prej odjemalec NATS zapisal SEVERE vsake 2 s) |
  | NATS spet teče | v sekundi tok pripravljen in porabnik ustvarjen |
  | porabnik ročno izbrisan (`nats consumer rm`) | v 30 s ustvarjen znova |

**Neodvisni pregled** je našel in popravljeno je:
- povezava, ki je ob zagonu brez NATS blokirala in zadrževala ustavitev storitve (zdaj v ozadju);
- dogodek, ki bi se po 50 neuspelih dostavah tiho izgubil (zdaj brez omejitve, z naraščajočo pavzo);
- napaka enega najemnika, ki je ustavila objavo za vse;
- dogodki iste dražbe, ki bi jih dve repliki lahko objavili v napačnem vrstnem redu (zdaj ključavnica najemnika);
- izbrisan tok ali porabnik, ki se ni obnovil.

## Omejitve

- En strežnik NATS, brez replikacije toka. Ob ponovnem zagonu ali selitvi poda nekaj sekund ni mogoče objavljati.
  Dogodki takrat počakajo v bazi.
- NATS še nima avtentikacije. Dostopen je samo znotraj gruče, vendar lahko vsak pod bere tok, v katerem je tudi
  rezervna cena.
- Med razpisom in dogodkom (običajno manj kot sekunda) je predmet v katalogu še `APPROVED` in ga je mogoče izbrisati.
  Dogodek takrat ne spremeni ničesar. Popolna zapora bi zahtevala rezervacijo prek gRPC.
- Najemnik, dodan kasneje, dobi dogodke od trenutnega položaja porabnika naprej. Starejših dogodkov tega najemnika
  v toku ne dobi.
- catalog-service še ne objavlja svojih dogodkov (tok `CATALOG`). Doda se, ko jih bo potrebovala druga storitev.
