# 16 Funkcije brez strežnika (serverless)

## Kaj dela funkcija

Prodajalec k predmetu doda fotografijo. Kupci je ne vidijo take, kot je bila naložena: funkcija
[`thumbnail-function`](https://github.com/rso-auctions/thumbnail-function) iz nje naredi dve manjši sliki, 400 px za
sezname in 1600 px za strani predmeta in dražbe. Napisana je za Azure Functions v TypeScriptu.

```
1. prodajalec ──PUT fotografija──▶ catalog-service ──▶ vsebnik photos (izvirnik, zaseben)
2.                                                        │ dogodek: nova datoteka
3.                                                        ▼
                                                  funkcija createThumbnails
4.                                                        │ 400 px in 1600 px, WebP
                                                          ▼
5. kupec ◀──GET slika── catalog-service ◀────── vsebnik photo-versions
```

1. catalog-service preveri, da je prijavljeni uporabnik lastnik predmeta in da je predmet še osnutek ali zavrnjen.
   Izvirnik shrani v Azure Blob Storage pod imenom `<najemnik>/<predmet>/<fotografija>`.
2. Nova datoteka v vsebniku sproži funkcijo. catalog-service zanjo ne ve in je ne kliče.
3. Funkcija sliko obrne tako, kot je bil obrnjen telefon, in jo zmanjša s knjižnico sharp.
4. Obe velikosti zapiše v drugi vsebnik.
5. Brskalnik dobi sliko prek catalog-service. Dokler je ni, dobi `404` s kodo `PHOTO_NOT_READY`, stran predmeta
   pokaže »Fotografija se pripravlja«, seznam pa prazen kvadrat. Čez nekaj sekund stran poskusi znova.

**Zasebnost.** Telefon v fotografijo zapiše kraj posnetka (EXIF). Iz fotografije avtomobila pred hišo bi kupec torej
izvedel naslov prodajalca. Nove slike teh podatkov nimajo, izvirnik pa nima javnega naslova.

## Zakaj ravno to v funkciji

- **Delo je redko in kratko, a zahtevno.** Dekodiranje fotografije za trenutek porabi veliko pomnilnika in procesorja,
  nato pa več ur ni dela. V catalog-service bi tekmovalo z zahtevami uporabnikov in določalo omejitev pomnilnika poda.
- **Plača se samo izvajanje.** Ko nihče ne nalaga fotografij, ne teče nobena instanca.
- **Prodajalec ne čaka.** Nalaganje se konča, ko je izvirnik shranjen.

## Sprožilec

Sprožilec je blob trigger v [`functions.ts`](https://github.com/rso-auctions/thumbnail-function/blob/dev/src/functions.ts).
Kako funkcija izve za novo datoteko, je odvisno od okolja:

| Okolje | Vir | Kako deluje |
| --- | --- | --- |
| Azure, načrt Flex Consumption | Event Grid | Blob Storage pošlje dogodek, Event Grid pokliče funkcijo takoj po nalaganju |
| Docker Compose | pregled vsebnika | emulator Azurite dogodkov ne pošilja, zato gostitelj sam vsakih nekaj sekund pogleda, ali je kaj novega |

## Prilagajanje obremenitvi

Dve ravni določata, koliko fotografij se obdeluje hkrati:

- **Znotraj ene instance:** največ 4 (`maxDegreeOfParallelism` v
  [`host.json`](https://github.com/rso-auctions/thumbnail-function/blob/dev/host.json)). Omejuje pomnilnik:
  štiri fotografije z 12 milijoni slikovnih pik hkrati porabijo približno 290 MB (izmerjeno), štiri največje dovoljene
  (60 milijonov) pa več kot 1 GB. Instanca zato potrebuje 2048 MB.
- **Število instanc:** Azure jih dodaja, ko dogodki čakajo, in odstrani, ko dela ni več. Nastavi se največje število
  instanc in velikost pomnilnika posamezne instance, pri nas 5 in 2048 MB.

Izmerjeno v Azure 26. 12. 2026 s fotografijami 4000 × 3000 (4 MB):

| Poskus | Izid |
| --- | --- |
| ena fotografija, ko ne teče nobena instanca | obe sliki sta bili na voljo 7,8 s po nalaganju, ker se mora instanca najprej zagnati |
| ena fotografija takoj zatem | obe sliki sta bili na voljo 2,0 s po nalaganju |
| 40 fotografij hkrati | vseh 40 uspešno, polovica v 12 s po nalaganju, zadnja po 15 s; delali sta dve instanci |

Pri 40 hkratnih fotografijah je bila polovica izvajanj krajša od 1,8 s, 95 % pa krajših od 2,1 s.

## Napake

| Kaj se zgodi | Kaj naredi funkcija |
| --- | --- |
| Shramba se ne odzove | gostitelj ponovi, skupaj petkrat; nato gre ime datoteke v vrsto `webjobs-blobtrigger-poison` |
| Datoteka ni slika ali je prevelika (nad 60 milijonov slikovnih pik) | opozorilo v dnevniku, brez ponavljanja, ker ne bi pomagalo |
| Isti dogodek pride dvakrat | iste datoteke zapiše še enkrat, rezultat je enak |
| Prodajalec medtem zamenja fotografijo ali izbriše predmet | funkcija po pisanju preveri, ali izvirnik še obstaja; če ne, izbriše, kar je zapisala |

## V Azure

Vire ustvari Terraform ([22](22-terraform.md)): shrambo, funkcijo na načrtu Flex Consumption, naročnino Event Grid in
Application Insights. Funkcija se v shrambo prijavi s svojo identiteto, zato v njenih nastavitvah ni ključa. V
Application Insights so izvajanja s trajanjem, instanco in dnevnikom.

## Kako se preveri

V Azure celo pot preveri `python3 aks/check_path.py avto` ([8](08-oblak.md)): prodajalec prek javnega naslova naloži
sliko, skripta pa počaka na pomanjšano.

V Docker Compose teče pravi gostitelj Azure Functions s funkcijo in Azurite namesto Blob Storage
([navodila](https://github.com/rso-auctions/platform#docker-compose)):

1. Prijava kot prodajalec, »Moji predmeti«, »Dodaj predmet«, izbira fotografije, »Shrani osnutek«.
2. Fotografija je v seznamu predmetov čez nekaj sekund. Pri poskusu s sliko 4000 × 3000 (2,7 MB) je bila sličica na
   voljo 3 sekunde po nalaganju, funkcija sama pa je delala pol sekunde.
3. Vsako izvajanje je v dnevniku: `docker compose -f compose/compose.yaml logs thumbnail-function`.

Testi funkcije preverijo velikosti, obračanje, odstranjene podatke EXIF in vse primere iz tabele napak, razen
ponavljanja, ki je delo gostitelja.

## Omejitve

- Vrste `webjobs-blobtrigger-poison` nihče ne bere. Če obdelava petkrat ne uspe, mora prodajalec fotografijo naložiti
  znova.
- catalog-service se v shrambo prijavi s ključem iz Secreta, ne z identiteto kot funkcija. Ključ odpre fotografije
  vseh najemnikov ([10](10-vec-najemnikov.md)).
- Prva fotografija po premoru čaka na zagon instance. Prodajalca to ne ustavi, ker se nalaganje konča prej.
