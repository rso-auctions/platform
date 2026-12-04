# platform

Shared infrastructure of the [RSO Auctions](https://github.com/rso-auctions) platform, deployed to the Kubernetes
cluster next to the services: databases and NATS JetStream now; Keycloak and Envoy Gateway follow.

| Component | Chart | Instances |
| --- | --- | --- |
| PostgreSQL 18 | [`helm/postgres`](helm/postgres) | `catalog-db` ([`values/catalog-db.yaml`](values/catalog-db.yaml)), `auction-db` ([`values/auction-db.yaml`](values/auction-db.yaml)) |
| NATS 2.15 with JetStream | official chart `nats/nats` 2.15.3 | `nats` ([`values/nats.yaml`](values/nats.yaml)) |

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

**Streams belong to the services** (implemented with the event publishing in the services). Each service creates
and updates its own stream on startup, so a stream changes together with the code that writes it: auction-service
the stream `AUCTIONS` (subjects `auction.<tenant>.<event>`), catalog-service `CATALOG` (`catalog.<tenant>.<event>`).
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
  event store, which is also its outbox, and publishes them afterwards. catalog-service publishes its events through
  an outbox table as well, so a NATS outage delays its events instead of losing them or failing the user's request. The data survives on the volume; moving the Azure Disk to another node adds about a minute. Three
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

## Deploying

Requirements: `kubectl` and `helm`, with the right cluster selected via `--kube-context`, and the NATS chart
repository (once):

```shell
helm repo add nats https://nats-io.github.io/k8s/helm/charts/
helm repo update nats
```

Local kind cluster (`kind create cluster --name rso`):

```shell
for db in catalog-db auction-db; do
  helm upgrade --install $db helm/postgres -f values/$db.yaml --kube-context kind-rso -n rso --create-namespace --wait
done
helm upgrade --install nats nats/nats --version 2.15.3 -f values/nats.yaml --kube-context kind-rso -n rso --create-namespace --wait
```

AKS (`rso-cluster`; fetch the credentials once with `az aks get-credentials -g rso-rg -n rso-cluster`):

```shell
for db in catalog-db auction-db; do
  helm upgrade --install $db helm/postgres -f values/$db.yaml --kube-context rso-cluster -n rso --create-namespace --wait
done
helm upgrade --install nats nats/nats --version 2.15.3 -f values/nats.yaml --kube-context rso-cluster -n rso --create-namespace --wait
```

To move to a newer NATS version, change `--version` in both commands and the version in this README together, after
reading the chart's release notes.

Then install the services from their own repositories ([catalog-service](https://github.com/rso-auctions/catalog-service#kubernetes-helm), [auction-service](https://github.com/rso-auctions/auction-service#kubernetes-helm)).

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
