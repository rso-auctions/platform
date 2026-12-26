# 23 API Gateway

## Vloga gatewaya

Vsa zunanja komunikacija gre skozi eno vstopno točko, [Envoy Gateway](https://gateway.envoyproxy.io/) 1.10. Envoy
Gateway je kontroler za Kubernetes Gateway API: v gruči teče kontroler, naš Helm chart
[`helm/edge`](https://github.com/rso-auctions/platform/tree/dev/helm/edge) pa opiše vstopno točko z viri Gateway API
(Gateway, HTTPRoute) in razširitvami Envoy Gateway (SecurityPolicy, BackendTrafficPolicy, ClientTrafficPolicy).
Kontroler iz njih ustvari pode Envoy in Service, na AKS z javnim IP-jem prek Azure load balancerja.

Gateway opravlja pet nalog:

1. **Usmerjanje po hostu in poti.**
2. **TLS:** HTTPS s certifikatom iz cert-managerja.
3. **Preverjanje dostopnih žetonov (JWT)** in najemnika.
4. **Omejevanje števila zahtev (rate limit).**
5. **Zaščita glav,** ki jih sme postaviti samo gateway.

## Usmerjanje

Vsaka dražbena hiša (najemnik) ima svoj host, `<najemnik>.<bazna domena>`. Primer: `avto.auctions.…` in
`tech.auctions.…`. Keycloak je na bazni domeni.

| Host in pot | Cilj | Datoteka |
| --- | --- | --- |
| `<najemnik>.<domena>/catalog/…` | catalog-service, z glavo `X-Tenant-Id: <najemnik>` | [`route-tenants.yaml`](https://github.com/rso-auctions/platform/blob/dev/helm/edge/templates/route-tenants.yaml) |
| `<najemnik>.<domena>/auction/…` | auction-service, z glavo `X-Tenant-Id` | isto |
| `<najemnik>.<domena>/…` (vse ostalo) | auction-web (Angular) | isto |
| `<najemnik>.<domena>/<storitev>/q/…` | `404` iz gatewaya, razen OpenAPI in Swagger UI | isto in [`httproutefilter-not-found.yaml`](https://github.com/rso-auctions/platform/blob/dev/helm/edge/templates/httproutefilter-not-found.yaml) |
| `<domena>/auth/realms/rso-auctions/…`, `/auth/resources/…` | Keycloak (samo realm aplikacije; administratorska konzola ni dosegljiva od zunaj) | [`route-keycloak.yaml`](https://github.com/rso-auctions/platform/blob/dev/helm/edge/templates/route-keycloak.yaml) |
| neznan host | `404` | |

Storitve zaupajo glavi `X-Tenant-Id`. Zato
[`clienttrafficpolicy.yaml`](https://github.com/rso-auctions/platform/blob/dev/helm/edge/templates/clienttrafficpolicy.yaml)
pred usmerjanjem odstrani iz vsake zahteve glave, ki jih sme postaviti samo gateway:
- `X-Tenant-Id` in `X-User-Id`;
- `Forwarded`, `X-Forwarded-*` in `X-Real-IP`.

Odjemalec tako ne more ponarediti najemnika, svojega IP-ja ali naslova, iz katerega Keycloak gradi svoje URL-je.

## TLS

[cert-manager](https://cert-manager.io/) 1.21 izda en certifikat za bazno domeno in vse hoste najemnikov
(`*.<domena>`) in ga pred iztekom obnovi
([`certificate.yaml`](https://github.com/rso-auctions/platform/blob/dev/helm/edge/templates/certificate.yaml)).
- **Port 443:** gateway ima poslušalca HTTPS, ki konča TLS. Do storitev v gruči nato govori navaden HTTP.
- **Port 80:** samo preusmeri na isti URL na HTTPS (`301`,
  [`route-https-redirect.yaml`](https://github.com/rso-auctions/platform/blob/dev/helm/edge/templates/route-https-redirect.yaml)).
- **HSTS (na AKS z domeno):** vsak odgovor na HTTPS ima `Strict-Transport-Security` (eno leto, s poddomenami). Brskalnik
  nato tudi prve zahteve ne pošlje več po HTTP. Do takrat je izklopljen, ker sta naslov in CA začasna, brskalnik, ki
  mu CA zaupa, pa bi si ga zapomnil za eno leto.
- **URL-ji za nazaj:** Envoy postavi `X-Forwarded-Proto: https`, zato Keycloak in storitve gradijo URL-je s `https`
  (izdajatelj žetona, glava `Location`).

Vir certifikata je odvisen od okolja:

| Okolje | Izdajatelj | Zakaj |
| --- | --- | --- |
| kind (razvoj) | lasten CA (`selfSigned`) | deluje brez domene in brez interneta; CA je v Secretu `edge-ca` in mu brskalnik ali `curl --cacert` zaupa |
| AKS, zdaj | lasten CA (`selfSigned`) | domene še ni, Let's Encrypt pa jo potrebuje; brskalnik zato opozori |
| AKS z domeno | Let's Encrypt, izziv DNS-01 na Cloudflare | samo DNS-01 da wildcard certifikat; žeton API za Cloudflare je v Secretu, ustvarjenem ročno, nikoli v repozitoriju |

## Preverjanje žetonov in najemnika

Vsaka pot najemnika ima svoj SecurityPolicy
([`securitypolicy.yaml`](https://github.com/rso-auctions/platform/blob/dev/helm/edge/templates/securitypolicy.yaml)):

- **Brez žetona** zahteva gre naprej. Katalog, seznam dražb in spletna aplikacija so javni. Katera končna točka
  zahteva prijavo in katero vlogo, odločata storitvi.
- **Z žetonom** gre zahteva naprej samo, če je žeton veljaven. To pomeni:
  - podpisan z enim od ključev Keycloaka (JWKS, gateway ga bere iz Keycloakovega Servicea v gruči);
  - izdan od javnega izdajatelja realma (`https://<domena>/auth/realms/rso-auctions`);
  - namenjen občinstvu `rso-api`;
  - še ne potečen.

  Neveljaven žeton dobi `401` že na gatewayu. Žeton se bere samo iz glave `Authorization: Bearer …`.
- **Najemnik:** žeton mora imeti v trditvi `tenant` najemnika, ki mu pripada host. Uporabnik avto hiše dobi na
  `tech.…` `403` že na gatewayu.

Storitvi isto preverita še enkrat in dodatno preverita vloge (obramba v globino): če bi kdo obšel gateway ali bi bil
ta napačno nastavljen, podatki drugega najemnika ostanejo nedosegljivi. Gateway iz žetona prenese id uporabnika
(`sub`) v glavo `X-User-Id`, ki jo potrebuje omejevanje po uporabniku.

## Omejevanje števila zahtev

BackendTrafficPolicy
([`backendtrafficpolicy.yaml`](https://github.com/rso-auctions/platform/blob/dev/helm/edge/templates/backendtrafficpolicy.yaml))
omeji zahteve z lokalnim rate limitom: šteje pod Envoy sam, brez Redisa. Nad mejo gateway vrne `429` z glavami
`X-RateLimit-*`. Meje so v vrednostih charta (`rateLimit`):

| Pravilo | Šteje se po | Privzeta meja | Zakaj |
| --- | --- | --- | --- |
| vse zahteve | IP odjemalca, posebej za vsako pravilo poti (spletna aplikacija, catalog, auction na vsakem hostu, Keycloak) | 600 / min | en odjemalec ne more preplaviti storitev |
| prijava in žetoni v Keycloaku (`POST`) | IP odjemalca | 30 / min | proti ugibanju gesel |
| ponudbe (`POST …/auctions/<id>/bids`) | uporabnik | 30 / min | najpogostejša in najdražja operacija; omejitev po uporabniku ne kaznuje vseh za enim IP-jem (NAT) |
| nove dražbe, novi predmeti (`POST`), fotografije (`PUT`) | uporabnik | 10 / min, 20 / min, 20 / min | pisanje v bazo, klic gRPC, pomnilnik ob nalaganju |

**Omejitve lokalnega štetja.**
- Vsaka replika Envoya šteje zase. Pri eni repliki to ni pomembno.
- Envoy Gateway šteje posebej za vsako pravilo poti. Odjemalec ima torej 600 zahtev na minuto za spletno
  aplikacijo in še toliko za vsako storitev.
- Skupno štetje čez več replik bi potrebovalo globalni rate limit z Redisom, kar na majhni gruči ni vredno virov.

## Docker Compose

Za lokalni zagon brez Kubernetesa je isti gateway opisan kot statična konfiguracija Envoy
([`compose/envoy.yaml`](https://github.com/rso-auctions/platform/blob/dev/compose/envoy.yaml)), z isto različico
Envoya, kot jo uporablja Envoy Gateway 1.10.
- **Enako:** usmerjanje, odstranjevanje glav ter preverjanje žetonov in najemnika (filtra `jwt_authn` in `rbac`).
- **Ni na Compose:** TLS in rate limit. Lokalno ni domene, vsi odjemalci pa pridejo z istega naslova.

## Preverjanje

16. 12. 2026 na lokalni gruči kind. Namesto storitev je bil nginx, drugo pa pravo: Envoy Gateway, cert-manager in
Keycloak z realmom. Preverjeno:

| Primer | Rezultat |
| --- | --- |
| HTTPS na `tech.…` | certifikat lastnega CA za `auctions.127-0-0-1.sslip.io` in `*.auctions.127-0-0-1.sslip.io`, `curl --cacert` brez napake |
| HTTP | `301` na isti URL na `https` (s potjo in poizvedbo) |
| brez žetona, z žetonom svojega najemnika | gre naprej |
| žeton tech na `avto.…` | `403` |
| pokvarjen ali spremenjen žeton | `401` |
| žeton tech v `?access_token=` na `avto.…` | prezrt: zahteva velja za neprijavljeno, gateway bere žeton samo iz glave `Authorization` |
| `/catalog/q/health` | `404` |
| meja 20 / min po IP (začasno znižana) | 20 × `200`, nato `429`; druga pravila poti in drug host imajo svoj števec |
| 12 × nova dražba istega uporabnika | 10 zahtev gre naprej, nato `429`, tudi z drugim žetonom istega uporabnika |
| 32 ponudb istega uporabnika, izmenično z `?x=…` in z `/` na koncu | po 30 `429`: pot se ujema tudi s poizvedbo in poševnico |
| brez žetona ali s ponarejenim `X-User-Id` | omejitev po uporabniku ne velja (glava se odstrani) |
| 32 prijav z istega IP-ja | po 30 `429` |

Na Docker Compose (z obema storitvama in demo uporabniki) isti primeri za žetone vrnejo enake odgovore.

Na AKS gateway teče na začasnem naslovu, ki je sestavljen iz njegovega IP-ja (poglavje [8](08-oblak.md)).

**Odprto:** domena. Ko bo, se `baseDomain` in izdajatelj zamenjata v `values/edge-aks.yaml`, naslov Keycloaka v
`values/keycloak-aks.yaml` in v obstoječem realmu, cert-manager pa izda certifikat Let's Encrypt.
