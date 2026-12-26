# platform

Shared infrastructure of the [RSO Auctions](https://github.com/rso-auctions) platform, deployed to the Kubernetes
cluster next to the services: databases, NATS JetStream, Keycloak and the Envoy Gateway entry point. The whole
system also runs on one machine with Docker Compose ([`compose/`](compose), see [Docker Compose](#docker-compose)).

| Component | Chart | Instances |
| --- | --- | --- |
| PostgreSQL 18 | [`helm/postgres`](helm/postgres) | `catalog-db` ([`values/catalog-db.yaml`](values/catalog-db.yaml)), `auction-db` ([`values/auction-db.yaml`](values/auction-db.yaml)), `keycloak-db` ([`values/keycloak-db.yaml`](values/keycloak-db.yaml)) |
| NATS 2.15 with JetStream | official chart `nats/nats` 2.15.3 | `nats` ([`values/nats.yaml`](values/nats.yaml)) |
| Envoy Gateway 1.10 (Gateway API) | official chart `oci://docker.io/envoyproxy/gateway-helm` 1.10.0, and [`helm/edge`](helm/edge) | `envoy-gateway` in namespace `envoy-gateway-system` ([`values/envoy-gateway.yaml`](values/envoy-gateway.yaml)); `edge` ([`values/edge.yaml`](values/edge.yaml) with [`edge-kind.yaml`](values/edge-kind.yaml) or [`edge-aks.yaml`](values/edge-aks.yaml)) |
| Prometheus 3.17, Grafana 13.4 | official charts `prometheus-community/prometheus` 31.3.1, `grafana-community/grafana` 15.5.4 | `prometheus`, `grafana` in namespace `monitoring` ([`values/prometheus.yaml`](values/prometheus.yaml), [`values/grafana.yaml`](values/grafana.yaml)) |
| Loki 3.7, Alloy 1.23 | official charts `grafana-community/loki` 22.6.1, `grafana/alloy` 1.17.0 | `loki`, `alloy` in namespace `monitoring` ([`values/loki.yaml`](values/loki.yaml), [`values/alloy.yaml`](values/alloy.yaml)) |
| Keycloak 26.8 | [`helm/keycloak`](helm/keycloak) | `keycloak` ([`values/keycloak.yaml`](values/keycloak.yaml), with [`keycloak-kind.yaml`](values/keycloak-kind.yaml) or [`keycloak-aks.yaml`](values/keycloak-aks.yaml)) with its database `keycloak-db` ([`values/keycloak-db.yaml`](values/keycloak-db.yaml), `postgres` chart) |

Every service has its own database (database per service): one release of the `postgres` chart per service, in the
same namespace as the service (`rso`).

## PostgreSQL

A small, single-instance PostgreSQL as a StatefulSet with a persistent volume (Azure Disk on AKS). It is our own
chart on the official `postgres` image, because the Bitnami images are no longer freely available and an operator
(CloudNativePG) costs more resources than the two-node cluster can spare.

The examples below use `catalog-db`; for another instance (e.g. `auction-db`) replace the release name, database
and user (`auction`).

A release named `catalog-db` creates:

| Resource | Content |
| --- | --- |
| StatefulSet `catalog-db` | one PostgreSQL pod, non-root (uid 999) with a read-only root filesystem, `pg_isready` probes, 128 MiB `/dev/shm` |
| PersistentVolumeClaim `data-catalog-db-0` | the data; kept when the release is uninstalled |
| Service `catalog-db` | port 5432, so the service connects to `jdbc:postgresql://catalog-db:5432/catalog` |
| Secret `catalog-db` | keys `username` and `password`; read by both PostgreSQL and the service |

**Password.** It is never in Git. On the first install the chart generates a random 32-character password; every
later `helm upgrade` reads the existing Secret and keeps it, because PostgreSQL applies `POSTGRES_PASSWORD` only when
it initializes an empty volume. The Secret survives `helm uninstall` together with the volume, so a reinstall still
opens the old data. `helm template` runs without a cluster and therefore always prints a new random password; only
`helm upgrade --install` against the cluster shows what will really be applied.

**Limits.** One replica: no replication, no automatic failover and no backups. A node drain (AKS upgrade) or a crash
means a short outage until the pod runs again, and the services report not ready meanwhile. Moving the Azure Disk to
another node adds about a minute. The AKS node pool has no availability zones, so the disk can attach to any node.

If a node *fails* (rather than being drained), Kubernetes keeps the StatefulSet pod in `Terminating` until the node
is back, so that two pods never write to the same disk. If the node does not return, delete the pod by hand:

```shell
kubectl delete pod catalog-db-0 -n rso --force --grace-period=0
```

**Fixed after the first install.**

- `database` and `username` are created only when PostgreSQL initializes the empty volume. Changing them later does
  not rename anything in the database, and a new username in the Secret locks the service out.
- `storage.size` and `storage.storageClass` belong to the StatefulSet's volume template, which Kubernetes does not
  allow to change: `helm upgrade` fails. To grow the volume (Azure Disk can grow, not shrink):

  ```shell
  kubectl patch pvc data-catalog-db-0 -n rso -p '{"spec":{"resources":{"requests":{"storage":"8Gi"}}}}'
  kubectl delete statefulset catalog-db -n rso --cascade=orphan   # the pod keeps running
  # set storage.size: 8Gi in values/catalog-db.yaml, then helm upgrade --install as below
  ```

- `image.tag` accepts only PostgreSQL 18 (`values.schema.json`). PostgreSQL 18 keeps its data in
  `/var/lib/postgresql/18/docker`, so a PostgreSQL 19 image would start an empty database next to the old one. A major
  upgrade needs `pg_upgrade` or a dump and restore.

**Starting over** (deletes all data of the instance):

```shell
helm uninstall catalog-db -n rso
kubectl delete pvc/data-catalog-db-0 secret/catalog-db -n rso
```

## NATS JetStream

The services exchange events over NATS JetStream (auction-service → catalog-service: auction scheduled, started,
ended, cancelled; catalog-service → auction-service: item updated, withdrawn). It is the official chart of the NATS
project, `nats/nats` from <https://nats-io.github.io/k8s/helm/charts/>, pinned to version 2.15.3 (NATS server
2.15.3); [`values/nats.yaml`](values/nats.yaml) holds what differs from the chart defaults. The chart has no
values schema, so a misspelled key is ignored silently: check a change with `helm template` before installing.

A release named `nats` creates:

| Resource | Content |
| --- | --- |
| StatefulSet `nats` | one NATS server with JetStream, non-root (uid 1000) with a read-only root filesystem and no Kubernetes API token; `/healthz` probes on the monitoring port 8222 |
| PersistentVolumeClaim `nats-js-nats-0` | the JetStream data (4 GiB, of which JetStream uses up to 3 GiB); kept when the release is uninstalled |
| Service `nats` | port 4222, so the services connect to `nats://nats:4222` |
| Service `nats-headless` | the pod itself, with the monitoring port 8222 (`/varz`, `/jsz`, `/healthz`) |
| ConfigMap `nats-config` | the server configuration rendered by the chart |
| PodDisruptionBudget `nats` | `maxUnavailable: 1`, so it never blocks a node drain |

**Streams belong to the services.** Each service creates and updates its own stream before it first publishes, so a
stream changes together with the code that writes it: auction-service the stream `AUCTIONS` (subjects
`auction.<tenant>.<event>`, at most 7 days and 512 MiB; consumed by catalog-service), later catalog-service
`CATALOG` (`catalog.<tenant>.<event>`, once another service needs its events).
The tenant in the subject lets a consumer filter by tenant. The consumers that update read models and statuses are
durable, so a service that was down reads the events it missed when it starts again; the live price updates for
the browser (SSE) use short-lived subscriptions that need no history.

Rules for the services' streams:

- **Bounded.** Every stream sets `max_age` and/or `max_bytes` with `discard: old`, at most 1 GiB each, so the
  streams together stay below JetStream's 3 GiB. Without a limit a stream grows until JetStream is full, and then
  every publish on every stream fails. With limits that add up to more than 3 GiB, the service whose stream comes
  second fails to create it and does not start. The event store in the database stays the source of truth; the
  stream only has to cover the time a consumer may be down.
- **Durable consumer names are unique per deployment.** A premium tenant runs its own copy of the services in its
  own namespace. Its consumers need their own durable names and a subject filtered to its tenant
  (`auction.<tenant>.>`), otherwise two deployments share one consumer and receive each other's events. From another
  namespace the server is `nats://nats.rso.svc.cluster.local:4222`.

**Limits.**

- One server: no JetStream replication. A restart or a node drain means a short outage (seconds; about a minute if
  the disk moves to another node), during which nothing can be published. auction-service keeps its events in its
  event store, which is also its outbox, and publishes them afterwards (measured on Docker Compose: the auction was
  created with NATS stopped, published within a second of NATS starting again, and catalog-service, whose
  consumer pulls again after missed heartbeats, updated the item 12 s after NATS was back). catalog-service will
  publish through an outbox table as well, so a NATS outage delays events instead of losing them or failing the
  user's request. The data survives on the volume; moving the Azure Disk to another node adds about a minute. Three
  servers would be needed for replicated streams, which the two-node cluster cannot afford.
- Streams are file-backed only (`memoryStore` disabled). `GOMEMLIMIT` (200 MiB) is a soft limit: the Go garbage
  collector works harder as the heap approaches it, well before the container limit of 256 MiB.
- No authentication yet: every pod in the cluster can connect, publish forged events or delete streams. It must
  never be exposed outside the cluster (it has no LoadBalancer or route). Restricting it is a later step, and
  NetworkPolicies alone are not enough today: the AKS cluster has no network policy engine
  (`az aks show -g rso-rg -n rso-cluster --query networkProfile.networkPolicy` returns `none`), so Kubernetes
  accepts NetworkPolicies but nothing enforces them. That step either enables an engine on the cluster or gives
  each service its own NATS user.
- A configuration change (`helm upgrade` with new values) restarts the pod, because the config-reloader sidecar is
  turned off to save a container.

**Fixed after the first install.** `config.jetstream.fileStore.pvc.size` belongs to the StatefulSet's volume
template, which Kubernetes does not allow to change: `helm upgrade` fails. `maxSize` (JetStream's share of the
volume) can change freely, up to about 3.6 GiB on the 4 GiB disk. To grow the volume (Azure Disk can grow, not
shrink):

```shell
kubectl patch pvc nats-js-nats-0 -n rso -p '{"spec":{"resources":{"requests":{"storage":"8Gi"}}}}'
kubectl delete statefulset nats -n rso --cascade=orphan   # the pod keeps running
# set pvc.size: 8Gi (and a larger maxSize) in values/nats.yaml, then helm upgrade --install as below
```

**A failed node.** As with PostgreSQL, Kubernetes keeps the pod in `Terminating` until the node is back. If it does
not return, delete the pod by hand: `kubectl delete pod nats-0 -n rso --force --grace-period=0`.

After the first install on AKS, check that the server could write its volume (Azure Disk with `fsGroup`): the log
shows `Store Directory: "/data/jetstream"` and no permission errors (`kubectl logs nats-0 -n rso`).

**Debugging** with a one-off `nats-box` pod, removed when the shell ends:

```shell
kubectl run nats-box -n rso --rm -it --restart=Never --image=natsio/nats-box:0.20.2 -- sh
# inside the pod
nats -s nats://nats:4222 stream ls
nats -s nats://nats:4222 stream info AUCTIONS
nats -s nats://nats:4222 sub 'auction.>'
```

**Starting over** (deletes all streams and messages):

```shell
helm uninstall nats -n rso
kubectl delete pvc/nats-js-nats-0 -n rso
```

## Keycloak

Sign-in for the platform: one realm, `rso-auctions`, for all tenants. Our own chart on the official image
`quay.io/keycloak/keycloak:26.8.2`, with its own PostgreSQL instance `keycloak-db` (the `postgres` chart above).

A release named `keycloak` creates:

| Resource | Content |
| --- | --- |
| Deployment `keycloak` | one Keycloak pod (production mode, `start`), non-root (uid 1000); probes on `/auth/health/*` of the management port 9000 |
| Service `keycloak` | port 8080; all endpoints under `/auth` (e.g. `/auth/realms/rso-auctions`), so the gateway can route `/auth` to Keycloak next to the services |
| ConfigMap `keycloak-realm` | the realm, from [`files/rso-auctions-realm.json`](helm/keycloak/files/rso-auctions-realm.json) |
| Secret `keycloak-admin` | the administrator of the `master` realm (`username`, `password`, generated on the first install and kept like the database password) |

**The realm `rso-auctions`:**

- **Tenant.** Every user has the attribute `tenant` (the auction house, e.g. `avto`; same rule as the services'
  tenant ids). Administrators must set it when they create or edit a user, and only they can see or change it; users cannot change it, neither on the
  account page nor anywhere else (declarative user profile). It reaches the tokens as the claim `tenant`, which the
  services compare with the tenant of the request (host or `X-Tenant-Id`).
- **Roles** (realm roles, claim `realm_access.roles`): `bidder`, `seller`, `moderator`, `tenant-admin`. Every new
  user gets `bidder` and `seller`; Keycloak's own defaults (`offline_access`, `uma_authorization`, account roles)
  are in the default role as well, but never reach the app's tokens (below).
- **Client `auction-web`**: the Angular app. Public client with the authorization code flow and PKCE (S256); no
  password grant, no implicit flow, no offline tokens. Its tokens carry only the four roles above (scope mapping,
  no full scope) and the audience `rso-api` alone, which the gateway and the services check, so a token issued for
  another client is not accepted. Refresh tokens rotate; each may be used twice, so two browser tabs refreshing
  at the same moment do not sign the user out.
- The realm's built-in `admin-cli` client is disabled (administration uses the `master` realm), so no client of the
  realm accepts a password grant.
- No self-registration: an administrator creates users (and sets their tenant). Brute-force protection is on;
  passwords need at least 10 characters.

**Addresses of the app** (`realm.web.*`: redirect URIs, web origins, post-logout redirects of the client
`auction-web`). [`values/keycloak.yaml`](values/keycloak.yaml) allows the Angular dev server
(`http://localhost:4200`); [`values/keycloak-kind.yaml`](values/keycloak-kind.yaml) adds the tenant hosts of the
kind gateway (`https://<tenant>.auctions.127-0-0-1.sslip.io`), one entry per tenant, because Keycloak allows no
wildcard in the host name. A new tenant needs its entries there as well as in `values/edge.yaml`.
[`values/keycloak-aks.yaml`](values/keycloak-aks.yaml) does the same for AKS, without the dev server.

**The realm file is imported only if the realm does not exist yet.** A later change of the file (or of
`realm.web.*` in the values) restarts the pod but does not change the existing realm; change it in the admin
console as well (Clients → `auction-web` → Valid redirect URIs, Valid post logout redirect URIs, Web origins), or,
on a development cluster, start over (below). On AKS, where the console is not reachable (below),
[`aks/web-addresses.sh`](aks/web-addresses.sh) writes the addresses from `values/keycloak-aks.yaml` into the realm.

**Address.** On kind `hostname` is empty: the token issuer follows the request, i.e. the public
address the gateway passes on (`X-Forwarded-Host`, `X-Forwarded-Proto`; on kind
`https://auctions.127-0-0-1.sslip.io/auth/realms/rso-auctions`), or `http://localhost:8080/…` through a
port-forward, which only suits development. On AKS `hostname` is the public HTTPS URL ending with
`/auth` (the chart refuses anything else), so tokens always carry the same issuer. With a `hostname`, calls from
inside the cluster (the services' OIDC discovery at `http://keycloak:8080/auth/realms/rso-auctions`) still get
in-cluster URLs for the keys and the token endpoint.

TLS ends at the gateway; Keycloak speaks plain HTTP inside the cluster and believes the `X-Forwarded-*` headers. The
gateway removes a client's own values and sets them itself (Envoy Gateway below), routes only
`/auth/realms/rso-auctions/` and `/auth/resources/` publicly (the admin console and the `master` realm, which has no
brute-force protection, stay reachable only through a port-forward) and redirects HTTP to HTTPS, so
`sslRequired: external` cannot be bypassed from outside. Still open:

- inside the cluster any pod could call Keycloak with its own `X-Forwarded-*` headers; limiting who may reach it
  (NetworkPolicy, see NATS) or `KC_PROXY_TRUSTED_ADDRESSES` for the gateway's pods closes that;
- where `hostname` is set (AKS), the admin console does not work: it redirects to the public host, and the gateway
  answers `404` there. Use the CLI below; Keycloak's setting for a separate console address (`KC_HOSTNAME_ADMIN`) is
  not in the chart yet.

**Limits.**

- One replica, no cluster. User sessions are stored in the database (persistent sessions, Keycloak's default), so
  a restart or a node drain does not sign anybody out; Keycloak is only unavailable until the new pod is ready
  (about 12 seconds on kind with the image already pulled, longer on the small AKS nodes). The Deployment uses
  `Recreate`, so two pods never run database migrations at the same time.
- Production mode without a custom image: Keycloak applies its build options (PostgreSQL, health, metrics, `/auth`)
  at every start, which adds a few seconds (about 3 on kind) and needs a writable root filesystem.
- Memory: request 768 MiB, limit 1 GiB, heap up to half of the limit.

**Administration** through a port-forward (admin console at <http://localhost:8080/auth/admin/>, only without
`hostname`, so not on AKS):

```shell
kubectl port-forward -n rso svc/keycloak 8080:8080
kubectl get secret keycloak-admin -n rso -o jsonpath='{.data.password}' | base64 -d; echo
```

The bootstrap administrator is temporary in Keycloak's eyes: for anything beyond development, create a permanent
administrator in the `master` realm and delete `admin`. Keycloak creates the bootstrap administrator only on the
very first start, so afterwards the Secret `keycloak-admin` no longer matches anything if `admin` is deleted, the
Secret is deleted (a new one gets a new random password) or `admin.username` changes; the commands below then need
the permanent administrator's credentials.

Creating a user of tenant `avto` from the command line (inside the pod, with Keycloak's own admin CLI):

```shell
kubectl exec -n rso deploy/keycloak -- sh -c '
  /opt/keycloak/bin/kcadm.sh config credentials --server http://localhost:8080/auth --realm master \
    --user "$KC_BOOTSTRAP_ADMIN_USERNAME" --password "$KC_BOOTSTRAP_ADMIN_PASSWORD" &&
  /opt/keycloak/bin/kcadm.sh create users -r rso-auctions -s username=ana -s email=ana@example.com \
    -s firstName=Ana -s lastName=Novak -s enabled=true -s "attributes.tenant=[\"avto\"]" &&
  /opt/keycloak/bin/kcadm.sh set-password -r rso-auctions --username ana --new-password "<password>" --temporary'
```

**Upgrading Keycloak** (`image.tag`, together with `appVersion` in `Chart.yaml`): the new version migrates the
database schema on its first start, and an older version cannot open a migrated database, so `helm rollback`
after a version change fails. Read the upgrade notes of every version in between and take a dump first:

```shell
kubectl exec -n rso keycloak-db-0 -- pg_dump -U keycloak -d keycloak -Fc > keycloak-$(date +%F).dump
```

To go back, restore the dump into an empty database (`pg_restore --clean`) and install the old version.

**Starting over** (deletes all users and the realm; the next start imports the realm file again):

```shell
helm uninstall keycloak keycloak-db -n rso
kubectl delete pvc/data-keycloak-db-0 secret/keycloak-db secret/keycloak-admin -n rso
```

## Envoy Gateway

The only entry point from outside. Envoy Gateway is a controller for the Kubernetes Gateway API: the official chart
installs the controller and the Gateway API CRDs (namespace `envoy-gateway-system`); our chart `edge` describes the
entry point itself, and the controller turns it into Envoy proxy pods and a Service.

| Resource (chart `edge`) | Content |
| --- | --- |
| GatewayClass `rso-auctions` | Envoy Gateway as the controller, with the proxy settings below |
| EnvoyProxy `edge-proxy` | one Envoy pod (64 MiB request, 256 MiB limit); its Service is a `LoadBalancer` with a public IP on AKS and `ClusterIP` on kind |
| Gateway `edge` | listeners for all hosts, routes only from the namespace `rso`: HTTPS on 443 (certificate below) and HTTP on 80, which only redirects to HTTPS; with `tls.enabled: false` everything on HTTP |
| Certificate `edge-tls` (cert-manager) | one certificate for `<baseDomain>` and `*.<baseDomain>`: from a CA of its own (`edge-ca`) on kind and, until the domain exists, on AKS; with the domain from Let's Encrypt (DNS-01 on Cloudflare) |
| HTTPRoute `https-redirect` | port 80: `301` to the same URL on `https` |
| HTTPRoute `keycloak` | `<baseDomain>/auth/realms/rso-auctions/…` and `/auth/resources/…` → Keycloak |
| HTTPRoute `tenant-<tenant>` | `<tenant>.<baseDomain>/catalog/…` → catalog-service, `/auction/…` → auction-service, with `X-Tenant-Id: <tenant>`; Quarkus' own endpoints (`/catalog/q/…`, `/auction/q/…`) only for OpenAPI and Swagger UI; everything else (`/`, `/racun`, …) → auction-web, the Angular app |
| HTTPRouteFilter `edge-not-found` | a `404` answered by Envoy, for the other `/q/…` endpoints (health with its check details) |
| ClientTrafficPolicy `edge` | removes headers that only the gateway may set from every request, before routing |
| SecurityPolicy `tenant-<tenant>` | checks access tokens on the tenant's host: a valid Keycloak token of this tenant or none at all |
| BackendTrafficPolicy `edge` | rate limits per client IP and per user (`429`) |

**Tenants by host.** Every tenant (auction house) has its own host, `<tenant>.<baseDomain>` (`avto.auctions.…`,
`tech.auctions.…`; an underscore in a tenant id becomes a hyphen). Its route sets `X-Tenant-Id` to the tenant; the
services trust this header, so it can only come from the gateway. A host that belongs to no tenant gets `404`. The
tenant list in [`values/edge.yaml`](values/edge.yaml) must match `rso.tenants.ids` of both services (their
`values-dev.yaml` and `values-prod.yaml`); a new tenant means adding it in all of them. Tenant ids follow the same
rule everywhere (`[a-z]([a-z0-9_]{0,29}[a-z0-9])?`), so every id is a valid host name. Together with the `tenant` claim of the
Keycloak token (checked on the gateway and again by the services, below), a user of one auction house cannot reach another.

**Keycloak on the base domain.** Only the realm `rso-auctions` (sign-in pages, tokens, keys) and the static
resources of its pages are routed; the admin console (`/auth/admin`) and the `master` realm are not reachable through
the gateway (`404`), only through a port-forward. Keycloak builds its URLs (token issuer, redirects, links in
emails) from the `X-Forwarded-*` headers, so the route sets `X-Forwarded-Host` to the base domain; Envoy sets
`X-Forwarded-Proto` and adds the real client IP to `X-Forwarded-For`.

**Headers only the gateway sets.** Envoy passes most request headers on as the client sent them, so the
ClientTrafficPolicy removes `Forwarded`, `X-Forwarded-For/-Host/-Port/-Prefix/-Proto/-Server`, `X-Real-IP` and
`X-Tenant-Id` from every request first; a client can then neither change Keycloak's URLs nor fake its IP or tenant.
On AKS, where Keycloak has a fixed public URL (`hostname`), it does not depend on these headers for its URLs.

**Quarkus endpoints.** Under `/<service>/q/` only `openapi` and `swagger-ui` are public
(`backends.publicQuarkusEndpoints`); health and anything added later get `404` from the gateway. The Kubernetes
probes call the pods directly, so they are not affected.

**Trying the same in Docker Compose.** The Envoy of Compose ([`compose/envoy.yaml`](compose/envoy.yaml)) checks
access tokens and the tenant the same way (Envoy's `jwt_authn` and `rbac` filters, written out by hand). TLS and the
rate limits are only in the cluster: on Compose every client comes from the same address.

**Paths stay unchanged.** Each service serves everything under its own prefix (`quarkus.http.root-path`: `/catalog`,
`/auction`; Keycloak `/auth`), so the gateway needs no rewriting and the services' OpenAPI documents keep working.

**Domain.** `baseDomain` is the project's address, `auctions.<own domain>`, with two DNS records pointing at the
gateway's public IP: `auctions.<domain>` and `*.auctions.<domain>`. Until the domain exists, AKS uses
`auctions.9-160-150-43.sslip.io`, made of the gateway's IP. The IP stays when the cluster is stopped and is lost only
with the gateway's Service. On kind it is `auctions.127-0-0-1.sslip.io`: the public DNS
service sslip.io answers every `*.127-0-0-1.sslip.io` name with `127.0.0.1`, so the tenant hosts work without any
DNS setup. Some routers and DNS filters (DNS-rebinding protection) refuse such answers; then `curl` with
`--resolve avto.auctions.127-0-0-1.sslip.io:8080:127.0.0.1` or a line per host in `/etc/hosts` does the same.

**HTTPS.** cert-manager (official chart, namespace `cert-manager`, [`values/cert-manager.yaml`](values/cert-manager.yaml))
issues one certificate for the base domain and all tenant hosts (`*.<baseDomain>`) and renews it before it expires;
the gateway ends TLS and talks plain HTTP to the services inside the cluster. Envoy then sets
`X-Forwarded-Proto: https`, so Keycloak and the services build `https` URLs (token issuer, `Location`). Where the
certificate comes from (`tls.issuer`):

- **kind**: a CA of its own (`selfSigned`), so the browser warns until the CA is trusted. Its certificate:
  `kubectl get secret edge-ca -n rso -o jsonpath='{.data.ca\.crt}' --context kind-rso | base64 -d > edge-ca.crt`
  (for `curl --cacert edge-ca.crt`, or add it to the system keychain).
- **AKS, for now**: also a CA of its own, because Let's Encrypt needs the domain. Get its certificate as on kind, with
  `--context rso-cluster`.
- **AKS with the domain**: Let's Encrypt (`letsEncrypt`) with the DNS-01 challenge on Cloudflare, the only challenge
  that gives a wildcard certificate. The new address also goes into `values/keycloak-aks.yaml` and, with
  `aks/web-addresses.sh`, into the running realm; otherwise the gateway refuses every token. The certificate needs a Cloudflare API token with Zone → DNS → Edit and Zone → Zone → Read, only for this
  zone, in a Secret created by hand before the chart (never in this repository):
  `kubectl create secret generic cloudflare-api-token -n rso --from-literal=api-token=<token> --context rso-cluster`.
  For the first try, use Let's Encrypt's staging server (`--set tls.letsEncrypt.server=https://acme-staging-v02.api.letsencrypt.org/directory`):
  the production one allows only a few failed attempts per hour. Once the staging certificate is issued, install
  again without it (delete the Secret `edge-tls` so a production certificate is issued at once).
- **HSTS** (`tls.hstsMaxAge`, one year once AKS has the domain): every answer on HTTPS tells the browser to use only
  HTTPS for the domain and its subdomains, so even the first plain-HTTP request is avoided next time. Off until then,
  on kind too: the address and the CA are temporary, and a browser that trusts the CA would remember it for a year.

**Access tokens on the gateway.** Every tenant route has a SecurityPolicy. A request without a token passes: the
catalog, the auctions and the web app are public, and the services decide which endpoints need a signed-in user and
which role. A request with a token passes only if the token is valid, i.e. signed with one of Keycloak's keys (fetched
from Keycloak's Service inside the cluster), from the realm's public issuer (`https://<baseDomain>/auth/realms/rso-auctions`),
for the audience `rso-api` and not expired (otherwise `401` from the gateway), and if its `tenant` claim is the tenant
of the host (otherwise `403`). A user of one auction house is thus stopped at the gateway already; the services check
token and tenant again and also the roles (defence in depth). The gateway passes the user's id (`sub`) on as
`X-User-Id` for the per-user rate limits; a client's own `X-User-Id` is removed first. The answers of the gateway are
plain text (`Jwt is expired`, `RBAC: access denied`), not the services' JSON errors.

**Rate limits.** Counted by the Envoy pod itself (local rate limit, no Redis needed; with several proxy replicas every
pod counts on its own, so the limits are per replica) and separately for every route rule: a client has its own
allowance for the web app, for catalog-service and for auction-service of every tenant host, and for Keycloak
(one bucket shared by all of them would need the global rate limit with Redis). Over the limit the gateway answers `429` with
`X-RateLimit-Limit/-Remaining/-Reset`; when several rules match a request, the strictest one decides
(`rateLimit` in [`helm/edge/values.yaml`](helm/edge/values.yaml)):

| Rule | Counted per | Default |
| --- | --- | --- |
| every request (web app, API, Keycloak) | client IP, per route rule | 600 / minute |
| sign-in and token requests to Keycloak (`POST /auth/realms/rso-auctions/…`), against password guessing | client IP | 30 / minute |
| bids (`POST /auction/api/v1/auctions/<id>/bids`) | user | 30 / minute |
| new auctions (`POST /auction/api/v1/auctions`) | user | 10 / minute |
| new items (`POST /catalog/api/v1/items`) | user | 20 / minute |
| photos (`PUT /catalog/api/v1/items/{id}/photo`) | user | 20 / minute |

The client IP is the real one on AKS (the load balancer keeps it, `externalTrafficPolicy: Local`); only IPv4
addresses are counted per client, as the cluster has no IPv6.

**Live prices** (Server-Sent Events) come under `/auction/api/v1/live`. Such an answer never ends, so that path has a
route rule of its own without a request timeout (`backends.services.auction.streamingPaths` in the chart); everything
else keeps Envoy's 15 s.

**Not yet** (later step): limiting which pods may reach the services directly (NetworkPolicies; see NATS above for the
missing policy engine on AKS).

**Trying it on kind** (after deploying everything below and the two services):

```shell
SVC=$(kubectl get svc -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=edge -o name --context kind-rso)
kubectl port-forward -n envoy-gateway-system $SVC 8443:443 8080:80 --context kind-rso
kubectl get secret edge-ca -n rso -o jsonpath='{.data.ca\.crt}' --context kind-rso | base64 -d > edge-ca.crt
curl --cacert edge-ca.crt https://avto.auctions.127-0-0-1.sslip.io:8443/catalog/api/v1/categories
curl --cacert edge-ca.crt https://tech.auctions.127-0-0-1.sslip.io:8443/auction/api/v1/auctions
curl --cacert edge-ca.crt https://auctions.127-0-0-1.sslip.io:8443/auth/realms/rso-auctions/.well-known/openid-configuration
curl -i -H 'Host: avto.auctions.127-0-0-1.sslip.io' http://127.0.0.1:8080/   # 301 to https://avto…/ (a port in Host would stay in Location)
```

The API works on any local port, except that the services' `Location` headers then name port 443 (the gateway
sends no `X-Forwarded-Port`). Keycloak's sign-in in a browser needs the gateway on port 443: the gateway gives
Keycloak the base domain without a port (`X-Forwarded-Host`), so its pages and redirects point at port 443:
`sudo kubectl port-forward -n envoy-gateway-system $SVC 443:443 --context kind-rso`.

**Upgrading Envoy Gateway:** read the release notes, then upgrade the CRDs first (Envoy Gateway's and the Gateway API
ones, experimental channel as in the first install), because Helm installs a chart's CRDs only once and never
upgrades them; then change `--version` in the commands below and in this README and run them:

```shell
helm template eg-crds oci://docker.io/envoyproxy/gateway-crds-helm --version <new version> \
  --set crds.gatewayAPI.enabled=true --set crds.envoyGateway.enabled=true \
  | kubectl apply --server-side --force-conflicts -f - --context <context>
```

**Removing it:** `helm uninstall edge -n rso`, `helm uninstall cert-manager -n cert-manager` and
`helm uninstall envoy-gateway -n envoy-gateway-system`. The CRDs
stay in the cluster (Helm does not delete them); on AKS the public IP of the gateway is released with the Service.

## Docker Compose

The whole system on one machine, without Kubernetes, for local development and quick checks:
[`compose/compose.yaml`](compose/compose.yaml). The same components and versions as in the cluster:

| Service | Content |
| --- | --- |
| `catalog-db`, `auction-db`, `keycloak-db` | PostgreSQL 18.7, one per service, data in named volumes |
| `nats` | NATS 2.15.3 with JetStream (file storage); `localhost:4222` |
| `azurite` | Azurite 3.38.0, the emulator of Azure Blob Storage, for photos of items; `localhost:10000` |
| `thumbnail-function` | the Azure Functions host with [`thumbnail-function`](https://github.com/rso-auctions/thumbnail-function), which makes the public sizes of photos; image built from the neighbouring checkout (x86-64 only, emulated on Apple silicon) |
| `keycloak-realm` | renders the realm file from [`helm/keycloak`](helm/keycloak) with [`compose/keycloak-values.yaml`](compose/keycloak-values.yaml) on every start, then exits; the chart stays the only source of the realm |
| `keycloak` | Keycloak 26.8.2 with the realm `rso-auctions`; its public address is fixed to `http://auctions.localhost:8000/auth`, the admin console is on `http://localhost:8180/auth/admin` (user `admin`, password `admin`) |
| `catalog-service`, `auction-service`, `auction-web` | images built from the neighbouring checkouts (`../catalog-service`, …), with the tenants `avto` and `tech`; the services with the cluster's memory limit (512 MiB, half of it heap); auction-service reads its rules from [`compose/auction-rules/rules.yaml`](compose/auction-rules/rules.yaml), and an edit there applies within 10 s without a restart |
| `envoy` | Envoy 1.40.2 (the version Envoy Gateway 1.10 runs) on `localhost:8000`, with the same routes and header rules as the gateway in the cluster ([`compose/envoy.yaml`](compose/envoy.yaml)) |

The base domain is `auctions.localhost`, laid out as in the cluster (`auctions.<domain>`): the app of a tenant is
`http://avto.auctions.localhost:8000` or `http://tech.auctions.localhost:8000`, with the API under `/catalog/…` and
`/auction/…` of the same host, and Keycloak on `http://auctions.localhost:8000/auth`. The app finds Keycloak on the
base domain of its host, and app and Keycloak share a site for cookies, so a signed-in user stays signed in across
reloads. Browsers and curl send every `*.localhost` name to the loopback address themselves, without DNS; tools that
do not, need a line per host in `/etc/hosts` (`127.0.0.1 avto.auctions.localhost` …). The ports are published on
`127.0.0.1` only (macOS tries `::1` first; browsers and curl then fall back to `127.0.0.1`). Passwords in the file
are fixed and meant only for this machine.

**Starting it.** The repositories `catalog-service`, `auction-service`, `auction-web` and `thumbnail-function` are checked out next to
`platform`, with their build requirements: JDK 25 and a `GITHUB_TOKEN` for the `contracts` artifact
([catalog-service](https://github.com/rso-auctions/catalog-service#requirements)), Node.js 24 or 26
([auction-web](https://github.com/rso-auctions/auction-web#requirements)). Build the applications first (the images
take the built files), then start everything:

```shell
export GITHUB_TOKEN=$(gh auth token)
(cd ../catalog-service && ./mvnw package -DskipTests)
(cd ../auction-service && ./mvnw package -DskipTests)
(cd ../auction-web && npm ci && npm run build)
(cd ../thumbnail-function && npm ci && npm run build)
docker compose -f compose/compose.yaml up -d --build --wait
```

Everything works without Azure, only photos of submitted items are then not checked. To check them, set
`CONTENT_SAFETY_ENDPOINT` and `CONTENT_SAFETY_KEY` in the shell before `up` (from `terraform output`,
[`terraform/README.md`](terraform/README.md)).

The first start takes a minute or two (Keycloak imports the realm). Users are created in the admin console (Users →
Add user, attribute `tenant` set to `avto` or `tech`, then Credentials), as in the cluster, or by the demo data below.

**Demo data** (this machine only; the cluster has its own users, see Deploying). With the stack running:

```shell
docker compose -f compose/compose.yaml --profile demo up demo-users demo-items
```

[`demo/users.sh`](compose/demo/users.sh) creates a seller, a moderator, a bidder and an administrator in each
tenant (`avto-prodajalec`, `avto-moderator`, `avto-kupec`, `avto-admin`, and the same with `tech-`), all with the password set in that
script. [`demo/items.sh`](compose/demo/items.sh) then writes items in every state into the catalog (a draft, one under
review, a rejected one, approved ones, ones in an auction, a sold one) and auctions into auction-service as it would
have stored them itself, events and read models: running ones with bids (one ends within the hour), one that starts in
two days and one that was sold. You can bid on them, and they end on their own. Both scripts use fixed ids and can run
again: nothing is duplicated, a stopped run is completed, and the demo auctions go back to their first state with new
end times (bids placed on them meanwhile are gone). `down -v` removes the data with everything else.

**Daily use:** `docker compose -f compose/compose.yaml logs -f catalog-service`; after a change in a service, build it
again and run `docker compose -f compose/compose.yaml up -d --build catalog-service`. After editing `envoy.yaml`, recreate
Envoy (`up -d --force-recreate envoy`): a running container keeps reading the old file. To work on a service in
`quarkus dev` instead, stop its container (`docker compose -f compose/compose.yaml stop catalog-service`); dev mode
starts its own database with Dev Services and answers on `localhost:8081` (catalog) or `localhost:8082` (auction),
and `ng serve` in auction-web sends its API calls there. For signing in, `ng serve` expects Keycloak on
`http://localhost:8080/auth` ([`public/config.json`](https://github.com/rso-auctions/auction-web/blob/dev/public/config.json)),
the kind cluster's port-forward; this Keycloak is on 8180 instead, so point `keycloak.url` there locally (not to be
committed) when using it.

**Stopping:** `docker compose -f compose/compose.yaml down` keeps the data; `down -v` deletes all volumes (every
database and JetStream). A changed realm file reaches Keycloak only through an empty Keycloak database, because the
realm is imported only if it does not exist yet; to reset just Keycloak (its users too):

```shell
docker compose -f compose/compose.yaml rm -sf keycloak keycloak-db
docker volume rm rso-auctions_keycloak-db
docker compose -f compose/compose.yaml up -d --wait
```

**Differences from the cluster:** a static Envoy instead of Envoy Gateway, so a new tenant needs a virtual host in
`envoy.yaml` (as well as `RSO_TENANTS_IDS` in `compose.yaml` and its addresses in `keycloak-values.yaml`); HTTP only;
one instance of everything; health checks only for the databases and Keycloak, which their dependants wait for
(Envoy starts without waiting and finds the services once they answer).

## Monitoring

Prometheus reads the metrics of catalog-service and auction-service from every replica (`/catalog/q/metrics`,
`/auction/q/metrics`), and Grafana shows them on the dashboard
[`monitoring/dashboards/auctions.json`](monitoring/dashboards/auctions.json): bidding (bids by outcome, answer times,
conflicts, events read per bid), auctions and events (running auctions, live streams, events waiting for NATS), and
the services themselves (requests, errors, CPU, memory). The same dashboard is used on Compose and in the cluster, and
its variable *Najemnik* limits the panels with a tenant (not answer times and database connections) to one.

On Compose, with the stack running:

```shell
docker compose --profile monitoring up -d   # in compose/
```

Grafana is then on <http://localhost:3000> without a sign-in, Prometheus on <http://localhost:9090>, and the mails of
the [alerts](#logs-and-alerts) in Mailpit on <http://localhost:8025>.

In the cluster both live in the namespace `monitoring`, from their official charts
([`values/prometheus.yaml`](values/prometheus.yaml), [`values/grafana.yaml`](values/grafana.yaml); commands in
[Deploying](#deploying)). Prometheus finds the pods through the Kubernetes API by their label
`app.kubernetes.io/name`, so new replicas and the premium tenant's services need no configuration; that tenant's
NetworkPolicy lets the namespace `monitoring` in. It keeps 7 days or 3 GB. Neither is reachable from outside:

```shell
kubectl port-forward -n monitoring svc/grafana 3000:80
kubectl get secret -n monitoring grafana -o jsonpath='{.data.admin-password}' | base64 -d   # user admin
```

Change a dashboard in the browser, export it as JSON and replace the file: changes made only in the browser are lost
when Grafana restarts.

### Logs and alerts

[Alloy](https://grafana.com/docs/alloy/latest/) reads what every container writes to its console and sends it to
[Loki](https://grafana.com/docs/loki/latest/), which Grafana searches. That covers our services, the gateway, Keycloak,
the databases and NATS. The dashboard *Dnevniki*
([`monitoring/dashboards/logs.json`](monitoring/dashboards/logs.json)) shows warnings and errors, and searches all logs.

catalog-service and auction-service write one JSON object per line. `level` and `tenant` become labels in Loki. The
request id does not, because it is different for every request; it stays in the line. The gateway makes the id and
passes it on as `X-Request-Id`, and the services return it with their answers. One id therefore finds the request in the
gateway, in auction-service and in the catalog-service it called:

```logql
{service=~".+"} |= "a1690104-3ae9-4d38-bc11-cf0536577a4a"
```

The gateway logs paths without the query string, which can hold codes of a sign-in.

Grafana checks these patterns every minute ([`monitoring/alerting/rules.yaml`](monitoring/alerting/rules.yaml)):

| Alert | Pattern in the logs |
| --- | --- |
| Storitvi je zmanjkalo pomnilnika | `java.lang.OutOfMemoryError` |
| Dogodek je zavržen | catalog-service could not read an event and dropped it |
| Katalog se ne odziva | auction-service's circuit breaker to the catalog is open |
| Dogodki ne pridejo v NATS | auction-service has not been able to publish for at least 2 minutes |
| Veliko napak v dnevniku | more than 10 lines of level `ERROR` from one service in 5 minutes |
| Veliko neuspelih prijav | more than 20 failed sign-ins at Keycloak in 5 minutes |

The rules look for the text of log lines: whoever changes such a line in a service changes the rule, too.

Everything goes to the contact point `opozorila`. On Compose that is Mailpit, a mailbox that delivers nothing. In the
cluster it is a Discord channel, whose webhook URL is in the Secret `grafana-alerting`. The Secret and the ConfigMap
with the rules must exist before Grafana is installed (`<context>` is `kind-rso` or `rso-cluster`):

```shell
kubectl create namespace monitoring --context <context>   # unless it exists
read -rs WEBHOOK_URL   # paste it; so it is not kept in the shell's history
kubectl create secret generic grafana-alerting --from-literal=webhook-url="$WEBHOOK_URL" --context <context> -n monitoring
kubectl create configmap grafana-alerting --from-file=monitoring/alerting --dry-run=client -o yaml \
  | kubectl apply --context <context> -n monitoring -f -
```

After a change of the rules, repeat the last command and restart Grafana
(`kubectl rollout restart deployment/grafana --context <context> -n monitoring`).

In the cluster Alloy asks the Kubernetes API for the logs, so it needs no access to the nodes, and it may read only
pods and their logs. It follows the namespaces `rso`, `tenant-premium` and `envoy-gateway-system`. Loki is one process
with a 4 GiB disk and keeps 7 days (48 hours on Compose).

### Load test

[`loadtest/run.sh`](loadtest/run.sh) makes a new auction on the Compose stack and lets 20 bidders bid on it with
[k6](https://k6.io) (in a container), by default 40 bids a second for 3 minutes. It needs the demo users and `jq`, and
leaves the auction and its bidders (`avto-load-01` to `-20`) behind. It fails if a bid gets neither accepted nor
refused by the rules, or if k6 cannot keep up the rate.

```shell
loadtest/run.sh          # or: loadtest/run.sh <bids per second> <seconds, at most 270>
```

## Premium tenant

Two ways of keeping tenants (auction houses) apart run side by side:

| | Shared tenants (pool): `avto`, `tech` | Premium tenant (silo): `premium` |
| --- | --- | --- |
| Services | one copy of catalog-service and auction-service in `rso` for all of them | its own copy in the namespace `tenant-premium` |
| Data | a PostgreSQL schema per tenant (`tenant_avto`, …) in the shared databases | its own databases (`catalog-db`, `auction-db`) in its namespace |
| Resources | shared | a ResourceQuota of its own: an upper bound, so it cannot starve the others (it reserves nothing for the tenant) |
| Network | the gateway's routes and the services' tenant checks | in addition a NetworkPolicy: from outside its namespace only the gateway and Prometheus reach its services, and nobody its databases |
| Shared by all | Keycloak (one realm, the `tenant` claim), NATS, the gateway with its policies, the web app, the storage account for photos with its function (kept apart by the first part of a file's name; the key opens all of it) | the same |

**The namespace** comes from the chart [`helm/tenant-namespace`](helm/tenant-namespace), with
[`values/tenant-premium.yaml`](values/tenant-premium.yaml):

| Resource | Content |
| --- | --- |
| ResourceQuota `tenant` | requests 1 CPU and 1.75 GiB memory, memory limits 3 GiB, 10 pods, 2 volumes with 10 GiB, no LoadBalancer or NodePort Services: one replica of each service and both databases, plus one extra pod of both services while they roll out at the same time |
| LimitRange `tenant` | requests (50m CPU, 128 MiB) and a limit (256 MiB) for a container that sets none, since the quota refuses pods without them; at most 1 GiB per container |
| NetworkPolicy `tenant-ingress` | incoming traffic only from pods of the same namespace (auction-service → catalog-service over gRPC, services → databases) and to port 8080 from the gateway's Envoy pods and the namespace `monitoring` (Prometheus); outgoing traffic stays open (Keycloak and NATS in `rso`, DNS, external APIs) |
| ReferenceGrant `routes-from-rso` | lets the gateway's routes in `rso` send traffic to Services in this namespace (Gateway API refuses cross-namespace backends without it) |

**The gateway.** `isolatedTenants` in [`values/edge.yaml`](values/edge.yaml) gives `premium.<baseDomain>` the same
route, policies (tokens, tenant check, rate limits) and web app as every tenant, but `/catalog` and `/auction` go to
the Services in `tenant-premium`. Its users are ordinary users of the realm with `tenant = premium`.

**The services** are the same images and Helm charts, with `values-tenant-premium.yaml` on top (only the tenant
`premium`, one replica, Keycloak by its full name in `rso`); their CD deploys this copy too, once the namespace has
its databases. The isolation is inbound: the tenant's pods may still call out (Keycloak, NATS and, as `rso` has no
policy of its own, the shared pods). The shared copy in `rso` does not know the tenant `premium`, so it can never serve it by mistake.

**Network policies on AKS.** The cluster runs Azure CNI overlay without a network policy engine
(`networkPolicy: none`), so AKS stores the NetworkPolicy but does not enforce it; kind enforces it. Turning it on is
a change of the cluster, done once by hand while it runs: `az aks update -g rso-rg -n rso-cluster
--network-dataplane cilium` (Cilium enforces network policies). All node pools are reimaged at the same time, so
everything is down for a while, and the cluster cannot go back to the old data plane afterwards.

**Adding another premium tenant**: a `values/tenant-<id>.yaml`, the namespace and databases as below, an entry in
`isolatedTenants`, the Keycloak redirect URIs of its host, and the services' values with its id.

## Deploying

Requirements: `kubectl` and `helm`, with the right cluster selected via `--kube-context`, and the chart
repositories (once):

```shell
helm repo add nats https://nats-io.github.io/k8s/helm/charts/
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo add grafana-community https://grafana-community.github.io/helm-charts
helm repo add grafana https://grafana.github.io/helm-charts
helm repo update
```

Local kind cluster (`kind create cluster --name rso`):

```shell
for db in catalog-db auction-db keycloak-db; do
  helm upgrade --install $db helm/postgres -f values/$db.yaml --kube-context kind-rso -n rso --create-namespace --wait
done
helm upgrade --install nats nats/nats --version 2.15.3 -f values/nats.yaml --kube-context kind-rso -n rso --create-namespace --wait
helm upgrade --install keycloak helm/keycloak -f values/keycloak.yaml -f values/keycloak-kind.yaml --kube-context kind-rso -n rso --wait --timeout 10m
helm upgrade --install envoy-gateway oci://docker.io/envoyproxy/gateway-helm --version 1.10.0 -f values/envoy-gateway.yaml \
  --kube-context kind-rso -n envoy-gateway-system --create-namespace --wait
helm upgrade --install cert-manager oci://quay.io/jetstack/charts/cert-manager --version v1.21.3 -f values/cert-manager.yaml \
  --kube-context kind-rso -n cert-manager --create-namespace --wait
# premium tenant: its namespace and databases (the services follow from their repositories, -n tenant-premium)
helm upgrade --install tenant-namespace helm/tenant-namespace -f values/tenant-premium.yaml --kube-context kind-rso -n tenant-premium --create-namespace --wait
for db in catalog-db auction-db; do
  helm upgrade --install $db helm/postgres -f values/$db.yaml --kube-context kind-rso -n tenant-premium --wait
done
helm upgrade --install edge helm/edge -f values/edge.yaml -f values/edge-kind.yaml --kube-context kind-rso -n rso --wait
helm upgrade --install prometheus prometheus-community/prometheus --version 31.3.1 -f values/prometheus.yaml \
  --kube-context kind-rso -n monitoring --create-namespace --wait
helm upgrade --install loki grafana-community/loki --version 22.6.1 -f values/loki.yaml --kube-context kind-rso -n monitoring --wait
helm upgrade --install alloy grafana/alloy --version 1.17.0 -f values/alloy.yaml --kube-context kind-rso -n monitoring --wait
# Grafana needs the Secret and the ConfigMap grafana-alerting first: see "Logs and alerts"
helm upgrade --install grafana grafana-community/grafana --version 15.5.4 -f values/grafana.yaml \
  --set-file dashboards.rso.auctions.json=monitoring/dashboards/auctions.json \
  --set-file dashboards.rso.logs.json=monitoring/dashboards/logs.json --kube-context kind-rso -n monitoring --wait
```

AKS (`rso-cluster`; fetch the credentials once with `az aks get-credentials -g rso-rg -n rso-cluster`):

```shell
for db in catalog-db auction-db keycloak-db; do
  helm upgrade --install $db helm/postgres -f values/$db.yaml --kube-context rso-cluster -n rso --create-namespace --wait
done
helm upgrade --install nats nats/nats --version 2.15.3 -f values/nats.yaml --kube-context rso-cluster -n rso --create-namespace --wait
helm upgrade --install keycloak helm/keycloak -f values/keycloak.yaml -f values/keycloak-aks.yaml --kube-context rso-cluster -n rso --wait --timeout 10m
helm upgrade --install envoy-gateway oci://docker.io/envoyproxy/gateway-helm --version 1.10.0 -f values/envoy-gateway.yaml \
  --kube-context rso-cluster -n envoy-gateway-system --create-namespace --wait
helm upgrade --install cert-manager oci://quay.io/jetstack/charts/cert-manager --version v1.21.3 -f values/cert-manager.yaml \
  --kube-context rso-cluster -n cert-manager --create-namespace --wait
# premium tenant: its namespace and databases (the services follow from their repositories, -n tenant-premium)
helm upgrade --install tenant-namespace helm/tenant-namespace -f values/tenant-premium.yaml --kube-context rso-cluster -n tenant-premium --create-namespace --wait
for db in catalog-db auction-db; do
  helm upgrade --install $db helm/postgres -f values/$db.yaml --kube-context rso-cluster -n tenant-premium --wait
done
helm upgrade --install edge helm/edge -f values/edge.yaml -f values/edge-aks.yaml --kube-context rso-cluster -n rso --wait
helm upgrade --install prometheus prometheus-community/prometheus --version 31.3.1 -f values/prometheus.yaml \
  --kube-context rso-cluster -n monitoring --create-namespace --wait
helm upgrade --install loki grafana-community/loki --version 22.6.1 -f values/loki.yaml --kube-context rso-cluster -n monitoring --wait
helm upgrade --install alloy grafana/alloy --version 1.17.0 -f values/alloy.yaml --kube-context rso-cluster -n monitoring --wait
# Grafana needs the Secret and the ConfigMap grafana-alerting first: see "Logs and alerts"
helm upgrade --install grafana grafana-community/grafana --version 15.5.4 -f values/grafana.yaml \
  --set-file dashboards.rso.auctions.json=monitoring/dashboards/auctions.json \
  --set-file dashboards.rso.logs.json=monitoring/dashboards/logs.json --kube-context rso-cluster -n monitoring --wait
```

A new cluster gets another public IP. Install `envoy-gateway`, `cert-manager` and `edge` (with `--create-namespace`)
first, read the IP with `kubectl get gateway edge -n rso --context rso-cluster`, write it with hyphens into
`values/edge-aks.yaml` and `values/keycloak-aks.yaml`, then run the whole block above in order.

**Demo users and a check of the whole path on AKS:**

```shell
aks/demo-users.sh                    # the users of Compose and two of premium, with a random password
python3 aks/check_path.py avto       # sign-in, item with photo, review, auction and bid through the public address; also: premium
# the password, for signing in by hand:
kubectl get secret demo-users -n rso --context rso-cluster -o jsonpath='{.data.password}' | base64 -d; echo
```

**Starting and stopping.** The cluster costs credit while it runs, so it is stopped when nobody needs it. Data, the
public IP and all installed releases stay; after a start everything comes back by itself, without installing again.
The disks and the public IPs are billed also while it is stopped. After a stop, Microsoft advises waiting 15 to 30
minutes before the next start.

```shell
az aks start -g rso-rg -n rso-cluster   # about 5 minutes
az aks stop -g rso-rg -n rso-cluster
az aks show -g rso-rg -n rso-cluster --query powerState.code -o tsv   # check: Stopped
```

To move to a newer NATS version, change `--version` in both commands and the version in this README together, after
reading the chart's release notes.

On AKS catalog-service also needs the Secret `photos-storage` in `rso` and `tenant-premium`
([`terraform/README.md`](terraform/README.md)); its pods do not start without it. The Secret `content-safety`,
described there too, is optional.

Then install the services and the web app from their own repositories (the services twice: in `rso` and, with
`values-tenant-premium.yaml`, in `tenant-premium`) ([catalog-service](https://github.com/rso-auctions/catalog-service#kubernetes-helm), [auction-service](https://github.com/rso-auctions/auction-service#kubernetes-helm), [auction-web](https://github.com/rso-auctions/auction-web#kubernetes-helm)). The gateway routes `/` of every tenant host to the Service `auction-web` (`backends.web` in [`helm/edge/values.yaml`](helm/edge/values.yaml)); until it is installed, those paths answer `500`.

A quick check from inside the database pod:

```shell
kubectl exec -n rso catalog-db-0 -- psql -U catalog -d catalog -c '\dn'
```

## PostgreSQL configuration

Instance values live in `values/<release>.yaml`; defaults and their meaning in
[`helm/postgres/values.yaml`](helm/postgres/values.yaml). `values.schema.json` checks them and rejects unknown keys,
so a typo fails the install instead of being ignored.

| Value | Purpose | Default |
| --- | --- | --- |
| `database`, `username` | database and its owner, created on the first start; fixed afterwards | none, required |
| `storage.size` | volume size; fixed afterwards (see above) | `4Gi`, the smallest Azure Disk size that is billed |
| `storage.storageClass` | storage class; fixed afterwards | cluster default (`standard` on kind, `managed-csi` on AKS) |
| `config.maxConnections` | `max_connections` | `50` |
| `config.sharedBuffers` | `shared_buffers` | `64MB` |
| `resources` | CPU and memory | requests `50m` / `128Mi`, limit `384Mi` |
| `image.tag` | PostgreSQL version, 18.x only | `18.7` |

## Branching strategy

- `main`: what runs in the AKS cluster.
- `dev`: day-to-day development; merged into `main` at milestones.
