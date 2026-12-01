# platform

Shared infrastructure of the [RSO Auctions](https://github.com/rso-auctions) platform, deployed to the Kubernetes
cluster next to the services: databases now; NATS JetStream, Keycloak and Envoy Gateway follow.

| Component | Chart | Instances |
| --- | --- | --- |
| PostgreSQL 18 | [`helm/postgres`](helm/postgres) | `catalog-db` ([`values/catalog-db.yaml`](values/catalog-db.yaml)), `auction-db` ([`values/auction-db.yaml`](values/auction-db.yaml)) |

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

## Deploying

Requirements: `kubectl` and `helm`, with the right cluster selected via `--kube-context`.

Local kind cluster (`kind create cluster --name rso`):

```shell
for db in catalog-db auction-db; do
  helm upgrade --install $db helm/postgres -f values/$db.yaml --kube-context kind-rso -n rso --create-namespace --wait
done
```

AKS (`rso-cluster`; fetch the credentials once with `az aks get-credentials -g rso-rg -n rso-cluster`):

```shell
for db in catalog-db auction-db; do
  helm upgrade --install $db helm/postgres -f values/$db.yaml --kube-context rso-cluster -n rso --create-namespace --wait
done
```

Then install the services from their own repositories ([catalog-service](https://github.com/rso-auctions/catalog-service#kubernetes-helm), [auction-service](https://github.com/rso-auctions/auction-service#kubernetes-helm)).

A quick check from inside the database pod:

```shell
kubectl exec -n rso catalog-db-0 -- psql -U catalog -d catalog -c '\dn'
```

## Configuration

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
