# 11 Preverjanje zdravja

## Tri vprašanja, tri končne točke

Storitvi uporabljata SmallRye Health. Kubernetes jima postavlja tri različna vprašanja in na vsako reagira drugače:

| Končna točka | Vprašanje | Kaj preveri | Kaj naredi Kubernetes ob napaki |
| --- | --- | --- | --- |
| `/q/health/started` | Se je storitev že zagnala? | aplikacija teče, migracije baze so končane | čaka, do 30 × 5 s, šele nato pod ponovno zažene |
| `/q/health/live` | Je proces še živ? | samo da aplikacija odgovarja | po treh neuspehih (30 s) pod ponovno zažene |
| `/q/health/ready` | Lahko zdaj streže zahteve? | povezava z bazo, v katalogu tudi strežnik gRPC | pod izloči iz Servicea; ne zažene ga znova |

Pred potjo je še predpona storitve, na primer `/catalog/q/health/ready`. Nastavitve so v
[predlogi Deploymenta](https://github.com/rso-auctions/catalog-service/blob/dev/helm/catalog-service/templates/deployment.yaml)
in vrednostih `probes`.

## Zakaj tako

- **Liveness ne preverja baze.** Če baza pade, ponovni zagon storitve ne pomaga. Če bi jo liveness preverjal, bi izpad
  baze sprožil neprestano ponovno zaganjanje vseh podov in s tem podaljšal izpad. Readiness jo preverja: pod ostane
  živ, a ne dobi prometa, in se vrne sam, ko se vrne baza.
- **Startup proba je ločena.** Prvi zagon ustvari sheme vseh najemnikov in na majhnem vozlišču traja. Brez nje bi moral
  biti liveness zelo popustljiv in bi zmrznjen pod zaznal prepozno.
- **NATS in druga storitev nista v readiness.** auction-service brez NATS še vedno sprejema ponudbe (dogodki počakajo v
  bazi), brez kataloga pa ne more samo razpisati nove dražbe. Če bi ju readiness preverjal, bi izpad ene komponente
  izklopil še vse, kar dela (poglavje [13](13-odpornost.md)).

## Ostale komponente

| Komponenta | Preverjanje |
| --- | --- |
| auction-web (nginx) | `/healthz` za liveness in readiness |
| PostgreSQL | `pg_isready` |
| NATS | `/healthz` na nadzornih vratih 8222 |
| Keycloak | `/auth/health/started`, `/live`, `/ready` na upravljavskih vratih 9000 |
| gRPC | standardna storitev `grpc.health.v1.Health` |

Gateway končnih točk zdravja ne objavi navzven (`404`), ker opisujejo notranjo zgradbo. Dostopne so samo v gruči.

Isto preverjanje uporabljata še nadgradnja in cevovod: Helm (`--wait`) čaka na readiness novih podov in se sicer vrne
na prejšnjo različico. Pokvarjena slika zato nikoli ne zamenja delujoče.

## Kako se preveri

Test `HealthEndpointTest` v obeh storitvah preveri vse tri končne točke. V gruči:

```shell
kubectl port-forward -n rso deploy/catalog-service 8080:8080 &
curl http://localhost:8080/catalog/q/health/ready
```

```json
{ "status": "UP", "checks": [ { "name": "gRPC Server", "status": "UP" }, { "name": "Database connections health check", "status": "UP" } ] }
```

Demo izpada baze:

```shell
kubectl scale statefulset catalog-db -n rso --replicas=0
kubectl get pods -n rso -w    # catalog-service: READY 0/1, RESTARTS ostane 0
kubectl scale statefulset catalog-db -n rso --replicas=1    # po nekaj sekundah spet 1/1
```
