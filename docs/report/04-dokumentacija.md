# 4 Dokumentacija

## Za koga je kaj

Dokumentacijo bere več vrst bralcev, zato ni na enem kupu:

| Bralec | Vprašanje | Kje je odgovor |
| --- | --- | --- |
| nov razvijalec | Kako to zaženem in kje je kaj? | README repozitorija |
| tisti, ki kliče storitev | Kaj pošljem in kaj dobim? | OpenAPI in Swagger UI, shema GraphQL, `.proto` |
| skrbnik gruče | Kako namestim, nadgradim ali vrnem prejšnjo različico? | README repozitorija `platform` |
| ocenjevalec | Kako je izpolnjena zahteva in zakaj tako? | to poročilo |
| kdor bere kodo | Zakaj je to napisano ravno tako? | komentarji ob kodi |

## README

README obeh storitev in vmesnika ima iste glavne razdelke, zato bralec ve, kje kaj najde: kaj je to, zahteve, lokalni
zagon, delovanje po delih, testi, namestitev, nastavitve, zgradba projekta in veje. README repozitorija `platform` je
urejen po komponentah gruče, `contracts` pa opisuje pravila za pogodbe in izdajo nove različice.

Razdelki o delovanju opišejo tudi, česa sistem **ne** naredi. Primer iz README za `auction-service`: kaj se zgodi s ponudbo,
če NATS ne dela. Take stvari se iz kode najtežje razberejo.

- [catalog-service](https://github.com/rso-auctions/catalog-service/blob/dev/README.md)
- [auction-service](https://github.com/rso-auctions/auction-service/blob/dev/README.md)
- [auction-web](https://github.com/rso-auctions/auction-web/blob/dev/README.md)
- [contracts](https://github.com/rso-auctions/contracts/blob/main/README.md)
- [platform](https://github.com/rso-auctions/platform/blob/dev/README.md)

## Dokumentacija API

Opis REST nastane iz kode. Končne točke s primeri in napakami so zapisane v vmesnikih `*ApiSpec`, storitev pa jih objavi kot
OpenAPI in Swagger UI. Shema GraphQL prav tako nastane iz kode. Pri gRPC je obratno: najprej je napisana pogodba `.proto`,
koda nastane iz nje. Poti in tipi se zato ne morejo raziti s kodo. Opise in primere pišemo ročno, zato jih preverimo ob
pregledu. Podrobnosti so v poglavju
[5](05-api-dokumentacija.md).

## Kako ostane ažurna

- **Dokumentacija je v istem commitu kot koda.** Sprememba je končana šele s popravljenim README.
- **Pregled preverja oboje.** Pred objavo pogledamo tudi, ali besedilo opisuje, kar koda res počne.
- **Vse je Markdown v Gitu.** Vidi se, kdaj in zakaj se je kaj spremenilo, GitHub pa besedilo in diagrame (Mermaid)
  prikaže brez dodatnih orodij.

Jezik je izbran po bralcu: README in komentarji so v angleščini, kot je običajno pri kodi, poročilo pa v slovenščini.

## Kako preveriti

Odpri README katerega koli repozitorija in po njem zaženi storitev. Ko teče Docker Compose, je Swagger UI na
<http://avto.auctions.localhost:8000/catalog/q/swagger-ui> in
<http://avto.auctions.localhost:8000/auction/q/swagger-ui>.
