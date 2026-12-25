# 15 Grafični vmesnik

## Kaj uporabnik vidi

Vmesnik `auction-web` je spletna aplikacija v ogrodju **Angular**. Vsaka dražbena hiša ima svoj naslov, ime in barvo,
aplikacija pa je ista.

Pot enega predmeta gre skozi skoraj vse strani:

1. **Prodajalec** na *Moji predmeti* doda predmet in ga pošlje v pregled.
2. **Moderator** ga na strani *Pregled predmetov* odobri ali zavrne z razlogom. Zavrnjenega prodajalec popravi in pošlje znova.
3. Prodajalec za odobren predmet razpiše dražbo: izklicna cena, po želji najnižja prodajna cena, konec.
4. **Kupec** dražbo najde na prvi strani ali v katalogu, jo odpre in ponudi. Cena se spreminja pred očmi, brez osveževanja.
5. Na *Moje ponudbe* vidi, kje vodi, kje ga je kdo prehitel in kaj je dobil.

![Stran dražbe](img/15-drazba.png)

## Strani in storitve

| Stran | Naslov | Od kod so podatki |
| --- | --- | --- |
| Dražbe | `/` | auction-service in kategorije iz catalog-service, REST |
| Dražba | `/drazbe/:id` | auction-service, REST in cena v živo (SSE); opis predmeta iz catalog-service, GraphQL |
| Katalog, predmet | `/katalog`, `/katalog/:id` | catalog-service, GraphQL; med dražbo tudi cena iz auction-service, REST |
| Moje ponudbe | `/moje-ponudbe` | auction-service, REST |
| Moji predmeti, obrazec, nova dražba | `/moji-predmeti` … | catalog-service in auction-service, REST |
| Pregled predmetov | `/pregled` | catalog-service, REST |
| Moj račun | `/racun` | podatki iz žetona |

Vse spremembe gredo prek REST. GraphQL je samo za brskanje po katalogu, kjer stran izbere polja, ki jih potrebuje
([17](17-graphql-grpc.md)).

Meni pokaže samo strani, ki jih uporabnik lahko uporabi. Kupec brez vloge moderatorja strani *Pregled predmetov* v meniju nima. To je
prijaznost, ne zaščita: pravico vedno preveri storitev ([24](24-iam-oidc.md)).

## Ena aplikacija za vse hiše

Brskalnik kliče API na istem naslovu, s katerega je dobil stran, na primer `avto.…/auction/api/v1/auctions`. Najemnika
iz naslova določi gateway ([10](10-vec-najemnikov.md)), zato ga aplikacija nikoli ne pošilja sama.

Ime in barvo hiše prebere iz datoteke `config.json`, ki je v gruči ConfigMap. Nova hiša ali druga barva zato ne potrebuje
nove slike.

## Ko gre kaj narobe

Uporabnik mora vedeti, kaj se je zgodilo in kaj lahko naredi. Nekaj primerov:

- **Odgovor na ponudbo se izgubi.** Ponudba je zavezujoča, zato stran ne reče "poskusite znova", ampak "ne vemo, ali je
  prispela, preverite svoj položaj".
- **Predmet se je medtem spremenil**, morda v drugem zavihku. Storitev spremembo zavrne (verzija zapisa), obrazec pa
  ohrani vpisano besedilo in uporabnik se odloči, ali ga vseeno shrani.
- **Prijava poteče med pisanjem.** Vpisano besedilo počaka v zavihku in je po prijavi spet v obrazcu.
- **Ena storitev ne dela.** Katalog je mogoče brskati tudi brez auction-service, licitirati pa brez kataloga. Manjka samo
  del strani, ki ga nedelujoča storitev napolni.

![Predmeti prodajalca](img/15-moji-predmeti.png)

## Dostopnost

Strani so uporabne s tipkovnico in bralnikom zaslona: polja imajo oznake, napake in izidi se preberejo, po dejanju
fokus ne ostane na gumbu, ki ga ni več. Prilagodijo se telefonu in temni temi.

## Namestitev

Angular se zgradi v statične datoteke, ki jih v podu streže nginx. Aplikacija ima svoj repozitorij, sliko, Helm chart
([7](07-helm.md)) in CI, ki preveri slog, požene teste in zgradi sliko ([6](06-ci-cd.md)).

## Kako preveriti

Po zagonu Docker Compose in demo podatkov (koraka sta v [24](24-iam-oidc.md#kako-smo-preverili)):

1. Na <http://avto.auctions.localhost:8000> se prijavi kot `avto-prodajalec`, dodaj predmet s fotografijo in ga pošlji v pregled.
2. Kot `avto-moderator` ga na strani *Pregled predmetov* odobri.
3. Kot prodajalec razpiši dražbo, kot `avto-kupec` v zasebnem oknu ponudi. V obeh oknih se cena spremeni hkrati.
4. Odpri še <http://tech.auctions.localhost:8000>: druga hiša, drugi predmeti, druga barva.

Isto pot od osnutka do dražbe smo 25. 12. 2026 preverili s klici API, prikaz strani prodajalca in moderatorja pa v
brskalniku. Avtomatski testi strani so v repozitoriju
[auction-web](https://github.com/rso-auctions/auction-web/tree/dev/src/app/features).

## Omejitve

- Seznam dražb na prvi strani še ne kaže fotografij; v katalogu in na strani dražbe so.
- Prijavna stran je Keycloakova in še ni v barvah hiše.
