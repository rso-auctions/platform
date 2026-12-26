# 9 Zunanji API

## Kaj dobimo od zunaj

Moderator pred objavo pregleda vsak predmet, tudi fotografijo. Pri tem mu pomaga
[Azure AI Content Safety](https://learn.microsoft.com/azure/ai-services/content-safety/overview): storitev, ki za sliko
pove, ali na njej vidi nasilje, spolno vsebino, sovražno vsebino ali samopoškodovanje. Takega modela sami ne bi mogli
narediti, prek API-ja pa ga dobimo z enim klicem REST.

**Izid je samo namig.** Model se lahko zmoti v obe smeri: na dražbi noža ali vojaške čelade lahko vidi nasilje,
sporno sliko pa spregleda. O predmetu zato vedno odloči človek.

## Pot ene fotografije

```mermaid
sequenceDiagram
    participant P as Prodajalec
    participant C as catalog-service
    participant S as Blob Storage
    participant A as Content Safety
    participant M as Moderator
    P->>C: odda predmet v pregled
    C-->>P: oddano
    Note over C: naprej v ozadju
    C->>S: fotografija, 1600 px
    C->>A: slika in ključ
    A-->>C: resnost po kategorijah
    C->>C: izid shrani k predmetu
    M->>C: odpre čakalno vrsto
    C-->>M: predmeti in izidi
```

1. Prodajalec odda predmet in takoj dobi odgovor. Preverjanje se začne šele, ko je oddaja shranjena v bazi.
2. catalog-service vzame pomanjšano fotografijo, ki jo je naredila funkcija ([16](16-serverless.md)). Če je še ni, jo
   počaka do ene minute.
3. Sliko pošlje v Content Safety. Ta za vsako od štirih kategorij vrne resnost 0, 2, 4 ali 6.
4. Kategorije z resnostjo vsaj 2 se shranijo k predmetu.
5. Moderator ob fotografiji vidi enega od štirih stavkov:

| Izid | Kaj piše |
| --- | --- |
| ni našel ničesar spornega | »Samodejni pregled na fotografiji ni našel spornega.« |
| našel je nekaj spornega | »Samodejni pregled opozarja: nasilje. Dobro si oglejte fotografijo.« |
| pregled še poteka | »Samodejni pregled fotografije še poteka. Osvežite seznam čez nekaj sekund.« |
| pregled ni uspel | »Fotografija ni bila samodejno pregledana.« |

Prodajalec izida ne vidi, da se mu ne bi zdel kot odločitev.

## Ko zunanja storitev odpove

Na zunanjo storitev nimamo vpliva. Oddaja, pregled in objava predmeta zato delajo enako, če je počasna, nedosegljiva ali
sploh ni nastavljena.

| Kaj se zgodi | Kaj naredimo |
| --- | --- |
| Ne odgovori v 5 s, vrne napako 5xx ali »preveč zahtev« (429) | še dva poskusa, približno sekundo narazen |
| Zahtevo zavrne, na primer zaradi napačnega ključa | brez ponavljanja, ker ne bi pomagalo |
| Tudi zadnji poskus ne uspe | v dnevnik gre opozorilo, moderator vidi, da fotografija ni pregledana |
| Hkrati je oddanih veliko predmetov | en pod preverja največ dve fotografiji naenkrat, druge počakajo |
| Pod se med preverjanjem ustavi | izid se izgubi; po treh minutah moderator vidi »ni bila pregledana« |

**Zakaj ne prek NATS.** Izgubljen namig ne naredi škode, ker fotografijo vseeno pogleda človek. Trajna vrsta bi dodala
sporočila in porabnika za podatek, ki ga nihče ne pogreša.

**Izid ne moti moderatorja.** Moderatorjeva odločitev velja za različico predmeta, ki jo ima na zaslonu. Če bi izid
zvišal številko različice, bi odločitev propadla z opozorilom, da se je predmet spremenil. Zato izid
shranimo brez spremembe številke, in to samo, če predmet še čaka na pregled z isto fotografijo.

## Zasebnost in ključ

- V Content Safety gre pomanjšana slika, ki nima več podatka o kraju posnetka. Imena prodajalca, naslova ali najemnika ne
  pošljemo.
- Ključ in naslov storitve sta v Secretu `content-safety`, ustvarjenem iz izpisa Terraforma ([22](22-terraform.md)). V
  repozitoriju ju ni.
- Brezplačni nivo dovoli 5000 slik na mesec in 5 zahtev na sekundo. Ko je mesečna količina porabljena, Azure zahteve
  zavrača in ne zaračuna ničesar.

## Kje je koda

| Del | Datoteka |
| --- | --- |
| Klic API-ja | [`ContentSafetyApi`](https://github.com/rso-auctions/catalog-service/blob/dev/src/main/java/si/fri/rso/auctions/catalog/photocheck/ContentSafetyApi.java) |
| Ponavljanje, napake, prag | [`ContentSafetyClient`](https://github.com/rso-auctions/catalog-service/blob/dev/src/main/java/si/fri/rso/auctions/catalog/photocheck/ContentSafetyClient.java) |
| Potek v ozadju | [`PhotoChecker`](https://github.com/rso-auctions/catalog-service/blob/dev/src/main/java/si/fri/rso/auctions/catalog/photocheck/PhotoChecker.java) |
| Prikaz moderatorju | [`moderation-page.ts`](https://github.com/rso-auctions/auction-web/blob/dev/src/app/features/moderation/moderation-page.ts) |

## Kako se preveri

**Avtomatski testi** (`PhotoCheckTest`) gredo od oddaje predmeta do čakalne vrste moderatorja. Content Safety nadomesti
majhen strežnik, ki odgovarja v isti obliki. Preverijo vse štiri izide, ponovitev po odgovoru 429, zavrnjeno zahtevo brez
ponovitve, čakanje na fotografijo in to, da se izid prejšnje fotografije ne prenese na novo.

**S pravo storitvijo** smo 26. 12. 2026 v Docker Compose pognali celotno pot, od nalaganja fotografije do ponudbe:

| Poskus | Izid |
| --- | --- |
| pravi ključ, neškodljiva slika | »nič spornega«; sam klic je trajal 0,4 do 0,7 s |
| napačen ključ (odgovor 401) | predmet je šel v pregled in bil odobren kot običajno, fotografija je označena kot nepregledana |

Isti dan zvečer smo novo različico namestili na AKS in celotno pot ponovili s skripto
[`check_path.py`](https://github.com/rso-auctions/platform/blob/dev/aks/check_path.py). Za najemnika `avto` in `premium` je
fotografijo preverila prava storitev in moderator je dobil izid »ni našel spornega«.

**Demo.** V Compose sta potrebni spremenljivki `CONTENT_SAFETY_ENDPOINT` in `CONTENT_SAFETY_KEY` (README platform). Kot
`avto-prodajalec` dodaj predmet s fotografijo in ga oddaj, kot `avto-moderator` odpri »Pregled predmetov«.

## Omejitve

- Opozorila na zares sporni sliki s pravo storitvijo še nismo preizkusili, samo z nadomestnim strežnikom. Preprosti
  risbi z grozilnim napisom je prava storitev dala oceno 0.
- Izgubljenega izida ne ponovimo sami. Predmet se znova preveri, ko ga prodajalec umakne in spet odda.
