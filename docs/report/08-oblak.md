# 8 Namestitev v oblak

## Kje teče

Celotna aplikacija teče v Azure Kubernetes Service (AKS), v gruči `rso-cluster` v regiji `belgiumcentral`. Zunaj gruče
so viri za fotografije: shramba, funkcija, ki fotografije pomanjša, in njuni pomožni viri ([22](22-terraform.md)).

AKS je upravljani Kubernetes: nadzorni del gruče vzdržuje Azure, naša so vozlišča, na katerih tečejo podi. Vozlišči
sta dve (`Standard_DS2_v2`, vsako 2 jedri in 7 GB). Več jih študentska naročnina ne dovoli, ker ima za to vrsto kvoto
štirih jeder.

![Dražba na javnem naslovu gruče AKS](img/08-drazba-na-aks.png)

| Imenski prostor | Kaj teče v njem |
| --- | --- |
| `rso` | catalog-service, auction-service in auction-web (po dve repliki), bazi obeh storitev, NATS, Keycloak s svojo bazo |
| `tenant-premium` | lastna kopija obeh storitev in baz za najemnika `premium` ([10](10-vec-najemnikov.md)) |
| `envoy-gateway-system`, `cert-manager` | vstopna točka in certifikati ([23](23-api-gateway.md)) |
| `monitoring` | Prometheus, Grafana, Loki, Alloy ([19](19-belezenje.md), [20](20-metrike.md)) |

## Pot zahteve

1. Brskalnik odpre `https://avto.auctions.9-160-150-43.sslip.io`. sslip.io je javni DNS, ki iz imena prebere naslov IP
   `9.160.150.43`, zato domena za preizkus ni potrebna.
2. Ta IP je Azure ustvaril, ko smo namestili gateway, in ga dodal izravnalniku obremenitve pred gručo.
3. Izravnalnik zahtevo poda Envoyu. Ta konča HTTPS, iz imena ugotovi najemnika in zahtevo pošlje pravi storitvi.
4. Storitvi in spletna aplikacija so dosegljive samo prek gatewaya. Baze, NATS, Grafana in Keycloakova konzola od
   zunaj niso dosegljive.

## Kako pride v gručo

**Podlaga ročno, storitve samodejno.** Baze, NATS, Keycloak, gateway in spremljanje se namestijo enkrat, z ukazi Helm
iz [README](../../README.md). Obe storitvi in spletno aplikacijo namesti cevovod ([6](06-ci-cd.md)): združitev `dev` v
`main` požene teste, zgradi sliko in zamenja pode.

Prva namestitev celote je 26. 12. 2026 trajala 11 minut, od pripravljene gruče do vseh delujočih podov. Največ
časa je vzel prvi zagon Keycloaka (3 minute).

## Odločitve

- **Gruča teče samo, ko jo potrebujemo.** Študentski kredit je omejen, zato je sicer ustavljena. Podatki, javni IP in
  nameščeni charti ostanejo, po zagonu (približno 5 minut) se vse spet zažene samo
  od sebe.
- **Baze v gruči, ne kot storitev Azure.** Pet majhnih baz PostgreSQL v gruči stane manj kot pet upravljanih. Slaba
  stran je, da samodejnih varnostnih kopij nimamo in da nadgradnje naredimo sami.
- **Zahteve po virih so majhne in zapisane.** Vsi podi skupaj zahtevajo približno 1,3 jedra in 4,7 GB, zato zadoščata
  dve vozlišči.
- **Geslo demo uporabnikov** v gruči je naključno in shranjeno v Secretu. Tisto iz repozitorija je javno, zato velja
  samo za lokalni zagon.

## Kako smo preverili

26. 12. 2026 smo prek javnega naslova prešli celotno pot, za najemnika `avto` in za `premium`:

| Korak | Izid |
| --- | --- |
| prijava prek Keycloaka (OIDC s PKCE) | uspe |
| prodajalec ustvari predmet in doda fotografijo | `201`, `200` |
| funkcija naredi pomanjšano sliko | na voljo 0,9 do 5,1 s po nalaganju |
| prodajalec odda predmet | `200` |
| prodajalec ga skuša sam odobriti | `403` |
| moderator ga odobri | `200` |
| prodajalec razpiše dražbo, auction-service prek gRPC preveri predmet | `201` |
| catalog-service prek NATS izve za dražbo | predmet je v dražbi po približno 1 s |
| kupec ponudi (samo `avto`) | `200` |
| na naslovu druge hiše tega predmeta ni (samo `avto`) | `404` |
| naslov druge hiše zavrne žeton iz hiše `avto` | `403` |

Med posodobitvijo catalog-service smo 260-krat zapored poklicali katalog. Vsi odgovori so bili `200`, posodobitev je
trajala 29 sekund. Prometheus je bral metrike vseh šestih podov storitev, Loki pa
je imel dnevnike storitev, baz, NATS-a, Keycloaka in gatewaya.

Preverjanje se ponovi z ukazi:

```shell
az aks start -g rso-rg -n rso-cluster        # približno 5 minut
kubectl get pods -A --context rso-cluster    # vsi podi so Running
python3 aks/check_path.py avto               # cela pot iz zgornje tabele, tudi za premium
az aks stop -g rso-rg -n rso-cluster         # na koncu vedno ustavimo
```

V brskalniku se odpre <https://avto.auctions.9-160-150-43.sslip.io>, opozorilo o certifikatu pa je treba sprejeti.

## Omejitve

- Domene še ni. Naslov je začasen, certifikat pa je podpisal naš CA, zato brskalnik opozori. Z domeno ga izda Let's
  Encrypt ([23](23-api-gateway.md)).
- Pravila NetworkPolicy so nameščena, vendar jih gruča brez omrežnega pogona ne uveljavlja
  ([10](10-vec-najemnikov.md)).
- Baze, NATS in Keycloak imajo po en pod. Če vozlišče odpove, se Keycloak čez nekaj minut sam zažene na drugem. Baze
  in NATS počakajo, da se vozlišče vrne ali da pod izbrišemo ročno. Tako dva poda nikoli ne pišeta na isti disk.
- Samodejnih varnostnih kopij baz ni.
- Diski in javna naslova IP se plačujejo tudi, ko je gruča ustavljena, do zdaj približno 0,12 € na dan.
