# 8 Namestitev v oblak

## Kje teče

Celotna aplikacija teče v Azure Kubernetes Service (AKS), v gruči `rso-cluster` v regiji `belgiumcentral`. AKS je
upravljani Kubernetes: nadzorni del gruče vzdržuje Azure, naša so vozlišča, na katerih tečejo podi. Vozlišči sta
dve (`Standard_DS2_v2`, vsako 2 jedri in 7 GB). Več jih študentska naročnina ne dovoli, ker ima za to vrsto kvoto
štirih jeder.

![Dražba na javnem naslovu gruče AKS](img/08-drazba-na-aks.png)

| Imenski prostor | Kaj teče v njem |
| --- | --- |
| `rso` | catalog-service, auction-service in auction-web (po dve repliki), njune baze, NATS, Keycloak |
| `tenant-premium` | lastna kopija obeh storitev in baz za najemnika `premium` ([10](10-vec-najemnikov.md)) |
| `envoy-gateway-system`, `cert-manager` | vstopna točka in certifikati ([23](23-api-gateway.md)) |
| `monitoring` | Prometheus, Grafana, Loki, Alloy ([19](19-belezenje.md), [20](20-metrike.md)) |

## Pot zahteve

1. Brskalnik odpre `https://avto.auctions.9-160-150-43.sslip.io`. sslip.io je javni DNS, ki iz imena prebere naslov IP
   `9.160.150.43`, zato domena za preizkus ni potrebna.
2. Ta IP pripada izravnalniku obremenitve, ki ga je Azure ustvaril, ko smo namestili gateway.
3. Izravnalnik zahtevo poda Envoyu. Ta konča HTTPS, iz imena ugotovi najemnika in zahtevo pošlje pravi storitvi.
4. Storitve, baze, NATS, Grafana in Keycloakova konzola nimajo javnega naslova.

## Kako pride v gručo

**Podlaga ročno, storitve samodejno.** Baze, NATS, Keycloak, gateway in spremljanje se namestijo enkrat, z ukazi Helm
iz [README](../../README.md). Obe storitvi in spletno aplikacijo namesti cevovod ([6](06-ci-cd.md)): združitev `dev` v
`main` zgradi sliko, požene teste in zamenja pode.

Prva namestitev celote je 26. 12. 2026 trajala 11 minut, od pripravljene gruče do vseh delujočih podov. Največ
časa je vzel prvi zagon Keycloaka (3 minute).

## Odločitve

- **Gruča teče samo, ko jo potrebujemo.** Študentski kredit je omejen, zato je sicer ustavljena. Podatki, javni IP in
  nameščeni charti ostanejo, po zagonu (približno 5 minut) se vse vrne samo.
- **Baze v gruči, ne kot storitev Azure.** Pet majhnih baz PostgreSQL z diskom je ceneje od upravljanih. Cena tega je,
  da za varnostne kopije in nadgradnje skrbimo sami.
- **Zahteve po virih so majhne in zapisane.** Vsi podi skupaj zahtevajo približno 1,3 jedra in 4,7 GB, zato zadoščata
  dve vozlišči.
- **Geslo demo uporabnikov** v gruči je naključno in shranjeno v Secretu. Tisto iz repozitorija je javno, zato velja
  samo za lokalni zagon.

## Kako smo preverili

26. 12. 2026 smo prek javnega naslova prešli celotno pot, za najemnika `avto` in za `premium`:

| Korak | Izid |
| --- | --- |
| prijava prek Keycloaka (OIDC s PKCE) | uspe |
| prodajalec ustvari in odda predmet | `201`, `200` |
| prodajalec ga skuša sam odobriti | `403` |
| moderator ga odobri | `200` |
| prodajalec razpiše dražbo, auction-service prek gRPC preveri predmet | `201` |
| catalog-service prek NATS izve za dražbo | predmet je v dražbi po približno 1 s |
| kupec ponudi (samo `avto`) | `200` |
| drug najemnik predmeta ne vidi in žetona ne sprejme (samo `avto`) | `404`, zavrnjeno |

Med posodobitvijo catalog-service smo 260-krat zapored poklicali katalog. Vsi odgovori so bili `200`, posodobitev je
trajala 29 sekund. Prometheus je bral metrike vseh šestih podov storitev, Loki pa
je imel dnevnike storitev, baz, NATS-a, Keycloaka in gatewaya.

## Omejitve

- Domene še ni. Naslov je začasen, certifikat pa je podpisal naš CA, zato brskalnik opozori. Z domeno ga izda Let's
  Encrypt ([23](23-api-gateway.md)).
- Fotografije na AKS še ne delajo, ker shramba in funkcija v Azure še nista ustvarjeni ([16](16-serverless.md),
  [22](22-terraform.md)).
- Pravila NetworkPolicy so nameščena, vendar jih gruča brez omrežnega pogona ne uveljavlja
  ([10](10-vec-najemnikov.md)).
- Baze, NATS in Keycloak imajo po en pod. Če odpove vozlišče, so nedosegljivi, dokler se pod ne zažene na drugem.
- Diski, javni IP in izravnalnik se plačujejo tudi, ko je gruča ustavljena.
