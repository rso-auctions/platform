# 2 Mikrostoritve in cloud-native aplikacija

## Kako smo razdelili aplikacijo

Aplikacija ima dve mikrostoritvi in grafični vmesnik. Meja med storitvama je tam, kjer se spremeni narava dela:

| Del | Odgovoren je za | Kaj je pri njem težko |
| --- | --- | --- |
| **catalog-service** | predmete: opis, kategorijo, moderacijo, iskanje | veliko branja, malo sprememb |
| **auction-service** | dražbe: razpis, ponudbe, zaključek, ceno v živo | veliko hkratnih sprememb iste dražbe, natančen čas |
| **auction-web** | kar vidi uporabnik | |

Predmet živi dolgo in se skoraj ne spreminja. Dražba je kratka, na koncu pa v nekaj sekundah dobi veliko ponudb. Ker sta
storitvi ločeni, izpad kataloga ne ustavi licitiranja, repliko dražb pa lahko dodamo brez dodajanja kataloga.

```mermaid
flowchart LR
    U[Brskalnik] --> E[Envoy Gateway]
    E --> W[auction-web]
    E -- REST, GraphQL --> C[catalog-service]
    E -- REST, SSE --> A[auction-service]
    A -- gRPC --> C
    A -- dogodki --> N[(NATS)]
    N -- dogodki --> C
    C --> CB[(baza kataloga)]
    A --> AB[(baza dražb)]
    C -- fotografije --> B[(Blob Storage)]
    B -- nova fotografija --> F[thumbnail-function]
    F -- manjše slike --> B
    C -- preverjanje fotografije --> K[Azure AI<br>Content Safety]
```

## Kako storitvi sodelujeta

Pot enega predmeta pokaže, zakaj sta med storitvama dva načina komunikacije.

1. Prodajalec odda predmet, moderator ga odobri. Vse to se zgodi samo v katalogu.
2. Prodajalec razpiše dražbo. auction-service mora **takoj** vedeti, ali je predmet odobren in čigav je, zato katalog
   vpraša prek **gRPC** in počaka na odgovor.
3. Dražba je razpisana. Katalog mora predmet označiti kot "na dražbi", a na to nihče ne čaka, zato auction-service pošlje
   **dogodek** v NATS. Če katalog takrat ne dela, dogodek počaka.
4. Dražba se konča. Tudi to katalog izve z dogodkom in predmet označi kot prodan ali spet prost.

Fotografije predmetov so v Azure Blob Storage. Manjše slike iz njih naredi funkcija brez strežnika
([16](16-serverless.md)). Oddano fotografijo preveri zunanja storitev Azure AI Content Safety in moderatorju pove, ali je
na njej kaj spornega ([9](09-zunanji-api.md)).

Odgovor, ki ga potrebujemo za nadaljevanje, je torej klic. Obvestilo o nečem, kar se je že zgodilo, je dogodek. Več je v
poglavjih [17](17-graphql-grpc.md) in [18](18-sporocilni-sistem.md).

## Zgradba storitve (clean architecture)

Storitvi imata enako osnovno zgradbo. Tako je sestavljen `auction-service`:

```mermaid
flowchart LR
    API["api<br>REST, SSE"] --> S["service<br>primeri uporabe"]
    S --> D["domain<br>pravila dražbe"]
    S --> P["persistence<br>baza"]
    S --> CL["clients<br>klic kataloga"]
    P --> D
    M["messaging<br>pošiljanje v NATS"] --> DB[("dnevnik dogodkov<br>v bazi")]
    P --> DB
```

Najpomembnejše pravilo: `domain` ne pozna ničesar zunaj sebe, ne REST, ne baze, ne NATS. Baza pozna pravila, pravila baze
ne.

Najbolje se to vidi pri ponudbi:

- [`AuctionResource`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/api/AuctionResource.java)
  sprejme zahtevo in preveri vlogo. O licitiranju ne ve ničesar.
- [`BiddingServiceImpl`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/service/impl/BiddingServiceImpl.java)
  naloži dražbo, ji preda ponudbo in shrani, kar iz tega nastane.
- [`Auction`](https://github.com/rso-auctions/auction-service/blob/dev/src/main/java/si/fri/rso/auctions/auction/domain/Auction.java)
  odloči, ali ponudba velja in kakšna je nova cena. Je navaden razred Java, brez Quarkusa in baze, zato se njegova
  pravila preizkusijo v nekaj milisekundah.

V katalogu so pravila preprostejša (v glavnem dovoljeni prehodi med stanji predmeta), zato so kar pri entiteti
[`ItemEntity`](https://github.com/rso-auctions/catalog-service/blob/dev/src/main/java/si/fri/rso/auctions/catalog/persistence/models/ItemEntity.java).
Ločen domenski sloj bi tam samo podvojil razrede.

Ena poenostavitev je zavestna: sloj `service` razrede za bazo in za klic kataloga uporablja neposredno, brez vmesnikov.
Vmesnik z eno samo izvedbo bi dodal kodo, ne pa ločitve.

## Cloud-native lastnosti

| Lastnost | Kaj pomeni tukaj |
| --- | --- |
| Storitev brez stanja | v podu ni ničesar, česar ne bi smeli izgubiti; stanje je v bazi in NATS-u, zato lahko pod kadar koli zamenjamo |
| Nastavitve iz okolja | ista slika teče povsod, razlike so v ConfigMapih in Secretih ([14](14-konfiguracija.md)) |
| Zdravje | Kubernetes ve, kdaj pod lahko streže in kdaj ga mora zagnati znova ([11](11-preverjanje-zdravja.md)) |
| Odpornost | izpad sosednje storitve ustavi samo tisto, kar jo res potrebuje ([13](13-odpornost.md)) |
| Opazljivost | dnevniki in metrike vseh podov so na enem mestu ([19](19-belezenje.md), [20](20-metrike.md)) |
| Mirna ustavitev | pod pred koncem dokonča začete zahteve |
| Avtomatska namestitev | potisk v `main` storitev zgradi, preizkusi in namesti; baze, NATS in gateway namestimo ročno s Helmom ([6](06-ci-cd.md)) |

## Namestitev na Kubernetes

Vsaka storitev je v gruči opisana z manifesti YAML, ki jih ustvari njen Helm chart ([7](07-helm.md)). Primer:
[`deployment.yaml`](https://github.com/rso-auctions/auction-service/blob/dev/helm/auction-service/templates/deployment.yaml).

- **Deployment** skrbi, da teče želeno število podov, in jih ob novi različici zamenja enega za drugim.
- **Service** jim da stalno ime, na primer `catalog-service`, ker se naslovi podov spreminjajo.
- **ConfigMap** in **Secret** nosita nastavitve in gesla.
- **PodDisruptionBudget** prepreči, da bi vzdrževanje vozlišča ustavilo vse pode hkrati. Ustvari se tam, kjer
  teče več podov, torej v produkciji.

Baze in NATS so **StatefulSet** z diskom, ki preživi zamenjavo poda.

**Kje je to že teklo.** Na lokalni gruči kind so 16. 12. 2026 tekli gateway, Keycloak in premium kopiji obeh storitev z
bazama ([10](10-vec-najemnikov.md)). Na AKS je od 26. 12. 2026 nameščena
celotna aplikacija ([8](08-oblak.md)).

## Razvojno okolje

Storitvi se razvijata v IntelliJ IDEA. Potrebni so JDK 25, Docker in žeton GitHub
(`GITHUB_TOKEN`), ker GitHub Packages tudi za javni paket `contracts` zahteva prijavo. Maven je priložen (`mvnw`), bazo pa
Quarkus v razvoju in testih zažene sam. Vmesnik potrebuje Node.js, nastavitve za VS Code so v repozitoriju.

```
auction-service
├── src/main/java        izvorna koda, po slojih od zgoraj
├── src/main/resources   nastavitve in migracije baze
├── src/main/docker      Dockerfile
├── src/test             testi
├── helm                 chart in vrednosti za vsako okolje
└── .github/workflows    CI/CD
```

Navodila za nov računalnik so v README obeh storitev in vmesnika, v razdelkih *Requirements* in *Running locally*. Za
celoten sistem so v README repozitorija `platform`, v razdelku *Docker Compose*.

## Kako preveriti

Celoten sistem na enem računalniku (navodila za predhodno gradnjo so v
[README](../../README.md#docker-compose)), iz mape `platform`:

```shell
docker compose -f compose/compose.yaml up -d --build --wait
curl http://avto.auctions.localhost:8000/catalog/api/v1/categories
curl http://avto.auctions.localhost:8000/auction/api/v1/auctions
```

V gruči:

```shell
kubectl get deployments,statefulsets,services,pods -n rso
```

## Omejitve

- Baze, NATS in Keycloak tečejo v eni repliki. Izpad vozlišča jih ustavi, dokler jih Kubernetes ne zažene drugje.
- Klic gRPC med storitvama je dostopen vsem v gruči in nima svoje prijave. Od zunaj ni dosegljiv.
