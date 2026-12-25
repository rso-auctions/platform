# 7 Helm charts

## Kaj Helm tu naredi

Chart je predloga za Kubernetes objekte z vrednostmi, ki se med okolji razlikujejo. Isti chart namesti storitev
lokalno, v produkcijo in še enkrat za premium najemnika, brez kopiranja YAML datotek.

| Chart | Kje | Kaj namesti |
| --- | --- | --- |
| `catalog-service` | [catalog-service/helm](https://github.com/rso-auctions/catalog-service/tree/dev/helm/catalog-service) | Deployment, Service (HTTP in gRPC), headless Service, ConfigMap, PodDisruptionBudget |
| `auction-service` | [auction-service/helm](https://github.com/rso-auctions/auction-service/tree/dev/helm/auction-service) | Deployment, Service, ConfigMap, ConfigMap s pravili dražb, PodDisruptionBudget |
| `auction-web` | [auction-web/helm](https://github.com/rso-auctions/auction-web/tree/dev/helm/auction-web) | Deployment z nginx, Service, ConfigMap, PodDisruptionBudget |
| `postgres`, `keycloak`, `edge`, `tenant-namespace` | [platform/helm](../../helm) | baze, prijava, vstopna točka, imenski prostor premium najemnika |
| NATS, Envoy Gateway, cert-manager | uradni charti z zaklenjeno verzijo | naše vrednosti so v [platform/values](../../values) |

## Okolja

Skupne vrednosti so v `values.yaml`, razlike v datoteki okolja:

| | dev (`values-dev.yaml`, kind) | prod (`values-prod.yaml`, AKS) | premium (`values-tenant-premium.yaml`) |
| --- | --- | --- | --- |
| slika | lokalno zgrajena, `pullPolicy: Never` | iz GHCR, oznaka SHA commita | kot okolje pod njo |
| replike | 1 | 2 | 1 (kvota imenskega prostora) |
| najemniki | `avto`, `tech` | `avto`, `tech` | samo `premium` |
| zahtevan pomnilnik | 256 MiB | 320 MiB | kot okolje pod njo |
| nivo dnevnika lastne kode | `DEBUG` | `INFO` | `INFO` |

Premium datoteka gre na vrh ene od prvih dveh (`-f values-prod.yaml -f values-tenant-premium.yaml`); zadnja prevlada.

## Odločitve

- **`values.schema.json`** preveri vrednosti pred namestitvijo. Tipkarska napaka v ključu ali napačen najemnik ustavi
  `helm upgrade`, namesto da bi pod padel ob zagonu.
- **Skrivnosti niso v chartu.** Geslo baze pride iz obstoječega Secreta. Chart pozna samo njegovo ime.
- **Sprememba konfiguracije zamenja pode.** Predloga poda nosi kontrolno vsoto ConfigMapa, ker se spremenljivke okolja
  preberejo samo ob zagonu. Izjema so pravila dražb: priklopljena so kot datoteka in se osvežijo brez ponovnega
  zagona (poglavje [14](14-konfiguracija.md)).
- **Nadgradnja brez izpada.** Nov pod mora biti pripravljen, preden stari odide, stari pa pred ustavitvijo še 5 s
  streže, da ga Service neha uporabljati. Replike so razporejene po vozliščih.
- **Varnost poda.** Brez korenskega uporabnika, brez dodatnih pravic, brez žetona za Kubernetes API.

## Kako se preveri

```shell
helm lint helm/catalog-service -f helm/catalog-service/values-dev.yaml
helm template catalog-service helm/catalog-service -f helm/catalog-service/values-prod.yaml --set image.tag=abc

helm upgrade --install catalog-service helm/catalog-service -f helm/catalog-service/values-dev.yaml -n rso
helm history catalog-service -n rso       # vsaka nadgradnja je nova revizija
helm rollback catalog-service 1 -n rso    # vrnitev na prejšnjo
```

V produkcijo namešča cevovod (poglavje [6](06-ci-cd.md)) z istim chartom.
