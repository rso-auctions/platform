# 10 Več najemnikov (multitenancy)

## Kaj je najemnik

Najemnik je dražbena hiša: na isti platformi teče več hiš z lastnimi uporabniki, predmeti, dražbami, kategorijami in
lastno podobo (ime, barva). Primeri: `avto` (avtomobili), `tech` (tehnika) in `premium`. Seznam najemnikov je fiksen
in pride iz konfiguracije (ni vmesnika za dodajanje).

Hkrati tečeta dva modela:

| | Skupni najemniki (pool): `avto`, `tech` | Premium najemnik (silo): `premium` |
| --- | --- | --- |
| Storitve | ena kopija catalog-service in auction-service za vse (namespace `rso`) | lastna kopija v namespaceu `tenant-premium` |
| Podatki | lastna shema PostgreSQL (`tenant_avto`, …) v skupni bazi storitve | lastni bazi v svojem namespaceu |
| Viri | skupni | lasten ResourceQuota (zgornja meja) in LimitRange |
| Omrežje | preverjanja na gatewayu in v storitvah | dodatno NetworkPolicy: do storitev in baz pridejo samo podi istega namespacea in gateway |
| Skupno vsem | Keycloak (en realm), NATS, gateway, spletna aplikacija, shramba za fotografije s funkcijo, preverjanje fotografij (Content Safety) | isto |

Pool je poceni (en komplet podov za vse). Silo da premium hiši ločeni bazi, ločene pode in jasno mejo za
varnostni pregled. Njena poraba je omejena, zato ne more zasesti gruče na račun drugih.

## Pot najemnika skozi sistem

1. **Host.** Vsak najemnik ima svoj host, `<najemnik>.<domena>`. Spletna aplikacija iz hosta prebere najemnika in
   pokaže njegovo ime in barvo
   ([`tenant.ts`](https://github.com/rso-auctions/auction-web/blob/dev/src/app/core/tenant/tenant.ts)).
2. **Gateway.** Pot najemnika postavi glavo `X-Tenant-Id` in najprej odstrani morebitno glavo odjemalca. Za premium
   najemnika pošlje `/catalog` in `/auction` v njegov namespace
   ([`route-tenants.yaml`](https://github.com/rso-auctions/platform/blob/dev/helm/edge/templates/route-tenants.yaml),
   `isolatedTenants`). Prijavljen uporabnik mora imeti v žetonu trditev `tenant` istega najemnika, sicer gateway vrne
   `403` (poglavje 23).
3. **Keycloak.** En realm `rso-auctions`. Atribut uporabnika `tenant` lahko nastavi samo administrator, v žeton pa
   pride kot trditev `tenant`.
4. **Storitev.** Vsaka storitev ima isti nabor razredov v paketih `tenancy` in `security`
   ([catalog-service](https://github.com/rso-auctions/catalog-service/tree/dev/src/main/java/si/fri/rso/auctions/catalog/tenancy),
   [auction-service](https://github.com/rso-auctions/auction-service/tree/dev/src/main/java/si/fri/rso/auctions/auction/tenancy)):
   - `TenantRequestFilter` prebere `X-Tenant-Id` in zavrne manjkajočega ali neznanega najemnika (`400`);
   - `TenantClaimFilter` (paket `security`) preveri, da je prijavljen uporabnik istega najemnika (`403 TENANT_MISMATCH`);
   - `SchemaTenantResolver` usmeri Hibernate v shemo najemnika (`multitenant=SCHEMA`); brez najemnika poizvedba
     odpove in nikoli ne pade v skupno shemo;
   - `TenantSchemaMigrator` ob zagonu ustvari shemo vsakega najemnika in nanjo izvede Liquibase, pod advisory lockom,
     da se lahko hkrati zažene več podov;
   - `TenantScope` nastavi najemnika za kodo zunaj zahteve HTTP (klici gRPC, porabniki NATS, preverjanje fotografij v ozadju).
5. **gRPC.** auction-service pošlje najemnika v metapodatku `x-tenant-id`. catalog-service ga preveri z enakim
   pravilom kot REST.
6. **NATS.** Najemnik je v subjectu (`auction.<najemnik>.…`) in v vsebini dogodka. Porabnik v catalog-service
   filtrira samo svoje najemnike, zavrže dogodek, pri katerem se subject in vsebina ne ujemata, in ga obdela v
   `TenantScope` tega najemnika (poglavje 18). Premium kopija ima svoje trajno ime porabnika.

## Premium najemnik v svojem namespaceu

Namespace `tenant-premium` pripravi chart
[`helm/tenant-namespace`](https://github.com/rso-auctions/platform/tree/dev/helm/tenant-namespace):

| Vir | Vsebina | Zakaj |
| --- | --- | --- |
| ResourceQuota | 1 CPU in 1,75 GiB pomnilnika za requests, 3 GiB za limits, 10 podov, 2 diska do 10 GiB, brez LoadBalancer in NodePort | zgornja meja: premium hiša ne more zasesti gruče na račun drugih (quota ji prostora ne rezervira; za to bi potrebovali še quoto na `rso` ali PriorityClass) |
| LimitRange | privzeti requests in limit za vsebnik brez njih, največ 1 GiB na vsebnik | quota zavrne pod brez requests in limits |
| NetworkPolicy | dohodni promet samo iz istega namespacea in iz podov gatewaya na port 8080 | podi drugih najemnikov ne dosežejo storitev in baz premium najemnika, tudi če bi bili kompromitirani |
| ReferenceGrant | poti gatewaya iz `rso` smejo do Serviceov v tem namespaceu | Gateway API brez dovoljenja ciljnega namespacea ne pusti poti v drug namespace |

Storitvi se namestita z istim Helm chartom in isto sliko, z dodatnimi vrednostmi `values-tenant-premium.yaml`:
- samo najemnik `premium`;
- ena replika;
- Keycloak s polnim imenom v `rso`.

Skupna kopija v `rso` najemnika `premium` ne pozna, zato ga tudi po pomoti ne more postreči. CD obeh storitev ob
vsakem deployu na `main` posodobi tudi kopijo v `tenant-premium`, če ta namespace obstaja.

## Preverjanje

- **Testi storitev:** `TenantIsolationTest` (podatki enega najemnika niso vidni drugemu), `TenantSchemaMigratorTest`,
  `TenantScopeTest`, `SecurityTest` (`TENANT_MISMATCH`) v obeh storitvah.
- **Gateway:** primeri v poglavju 23 (žeton drugega najemnika `403`).
- **Premium namespace na kind** (16. 12. 2026): Envoy Gateway, cert-manager in Keycloak so pravi. Premium kopiji
  catalog-service in auction-service z bazama sta v `tenant-premium`. Skupne storitve v `rso` je nadomeščal nginx.

  | Primer | Rezultat |
  | --- | --- |
  | `https://premium.…/catalog/api/v1/categories` | kategorije iz premium catalog-service |
  | prodajalec premium ustvari in odda predmet, moderator premium ga odobri, prodajalec ga da na dražbo | `201`; auction-service je predmet preveril prek gRPC znotraj namespacea |
  | seznam dražb na `premium.…` | nova dražba |
  | uporabnik `avto` na `premium.…` | `403` (gateway) |
  | sheme najemnikov v premium bazi catalog | samo `tenant_premium` |
  | pod v `rso` → `catalog-service.tenant-premium:8080` in `catalog-db.tenant-premium:5432` | oboje blokirano (NetworkPolicy) |
  | pod v `tenant-premium` → `catalog-service:8080` | `200` |
  | poraba quote (vrednosti za kind, prve meje quote) | requests 300m CPU in 768 MiB od 1 CPU in 1,5 GiB, limits 1792 MiB od 2,5 GiB, 4 podi od 10 |

Quota je po pregledu zvišana na 1,75 GiB za requests in 3 GiB za limits. Pri vrednostih za AKS morata imeti hkrati
prostor dva dodatna poda, ko se obe storitvi posodabljata ob istem času.

**Fotografije niso v silu.** Vsi najemniki imajo isto shrambo, ločuje jih prvi del imena datoteke, ki ga storitev vzame
iz hosta. Ključ v Secretu odpre celo shrambo, zato to ni tako močna ločitev kot pri bazah. Popolna bi bila s svojo
shrambo za premium najemnika.

**Odprto:** na AKS NetworkPolicy še ne velja, ker gruča nima omrežnega pogona za politike (README platform,
Premium tenant; vklop je enkraten ukaz na gruči).
