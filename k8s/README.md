# LivePoll on Kubernetes (k3d + Helm)

Owner: Dimitar Klifov. Runs the same 3 images as Docker Compose on a local
3-node Kubernetes cluster (k3d), first with plain manifests (`k8s/`), then as a
Helm chart (`helm/livepoll/`).

## What is in this folder

| File | What it creates |
| --- | --- |
| `00-namespace.yaml` | Namespace `livepoll`; everything else lives in it |
| `01-configmap.yaml` | ConfigMap with the vote options and the Redis/DB host names |
| `10-redis.yaml` | Redis Deployment + ClusterIP Service `redis` |
| `11-db.yaml` | PostgreSQL **StatefulSet** `db` with a 1 GiB PersistentVolumeClaim + Service `db` |
| `20-vote.yaml` | vote Deployment (2 replicas, spread over nodes, zero-downtime rolling update) + Service |
| `21-result.yaml` | result Deployment (1 replica, Socket.IO) + Service |
| `22-worker.yaml` | worker Deployment (no Service: nothing connects to it) |
| `30-ingress.yaml` | Ingress: `vote.localhost` and `result.localhost` through Traefik |
| `40-quota-limits.yaml` | ResourceQuota (namespace total) and LimitRange (per container) |
| `41-readonly-user.yaml` | ServiceAccount `viewer` with a read-only Role (no Secrets, no exec) |
| `50-backup.yaml` | CronJob `db-backup`: nightly `pg_dump`, keeps the last 7, on PVC `db-backups` |
| `tools/restore-job.yaml` | Job that restores a backup (not applied by `kubectl apply -f k8s/`) |

The database password is **not** in any file. The Secret `livepoll-db` is made from
your own `.env` (step 3), which Git ignores.

Every pod has CPU/RAM requests and limits. vote and result have readiness and
liveness probes on `/healthz`; Redis and PostgreSQL use `redis-cli ping` and
`pg_isready`.

## 1. Tools (Windows)

Docker Desktop running, then:

```powershell
winget install k3d.k3d
winget install Helm.Helm
```

Open a new PowerShell afterwards so the new commands are found.

## 2. Cluster and images

Run everything from the repo root (the folder with `docker-compose.yml`).

```powershell
k3d cluster create livepoll --agents 2 -p "80:80@loadbalancer" --api-port 127.0.0.1:6550
kubectl get nodes          # 3 nodes, all Ready
```

`--api-port 127.0.0.1:6550` matters on Windows: without it k3d points kubectl at
`host.docker.internal`, and kubectl times out (see Troubleshooting).

Build the 3 app images and copy them into the cluster's nodes:

```powershell
copy .env.example .env     # if you don't have .env yet; change the password
docker build --provenance=false --sbom=false -t livepoll/vote:dev ./vote
docker build --provenance=false --sbom=false -t livepoll/result:dev ./result
docker build --provenance=false --sbom=false -t livepoll/worker:dev ./worker
k3d image import livepoll/vote:dev livepoll/result:dev livepoll/worker:dev -c livepoll
```

- `--provenance=false --sbom=false` builds a plain single image. Without it, Docker
  Desktop adds extra build records, and `k3d image import` fails with
  `content digest ... not found`, while still printing "Successfully imported".
  Always read the whole import output for red `ERRO` lines.
- Do **not** import `redis:7-alpine` and `postgres:16-alpine`: they fail the same
  way. The cluster downloads them from Docker Hub by itself on first start.

## 3. Deploy with plain manifests

```powershell
kubectl apply -f k8s/00-namespace.yaml
kubectl create secret generic livepoll-db --from-env-file=.env -n livepoll
kubectl apply -f k8s/
kubectl get pods -n livepoll -o wide -w     # Ctrl+C when all are Running and READY 1/1
```

Open http://vote.localhost and http://result.localhost (Chrome/Edge resolve
`*.localhost` to your own laptop by themselves).

## 4. Deploy with Helm instead

Plain manifests and Helm create the same objects with the same names, so use one at
a time. To switch to Helm, delete the plain version first. Deleting the namespace
also deletes its volumes, so the votes start from zero:

```powershell
kubectl delete namespace livepoll
kubectl create namespace livepoll
kubectl create secret generic livepoll-db --from-env-file=.env -n livepoll
helm install livepoll ./helm/livepoll -n livepoll
helm list -n livepoll
```

Settings are in `helm/livepoll/values.yaml` (image tags, replicas, hosts, vote
options, quota, backup schedule). Override any of them with `--set`.

## 5. Demo commands

**Pods spread over 3 nodes** (look at the NODE column):

```powershell
kubectl get pods -n livepoll -o wide
```

**Self-healing**: delete a vote pod and watch a new one start.

```powershell
kubectl get pods -n livepoll -l app=vote -w        # in a second window
kubectl delete pod -n livepoll -l app=vote --wait=false
```

Votes survive deleting the database pod too, because the StatefulSet reattaches the
same volume: `kubectl delete pod db-0 -n livepoll`.

**Rolling update and rollback (Helm)**: build a changed vote image with a new tag.

```powershell
docker build --provenance=false --sbom=false -t livepoll/vote:v2 ./vote
k3d image import livepoll/vote:v2 -c livepoll
helm upgrade livepoll ./helm/livepoll -n livepoll --set vote.image.tag=v2
kubectl rollout status deploy/vote -n livepoll
helm history livepoll -n livepoll
helm rollback livepoll 1 -n livepoll
```

`maxUnavailable: 0` means the old pods stay until the new ones are Ready, so voting
keeps working during the update.

**Quota and limits**:

```powershell
kubectl describe resourcequota -n livepoll
kubectl describe limitrange -n livepoll
```

**Read-only user**:

```powershell
kubectl auth can-i list pods -n livepoll --as=system:serviceaccount:livepoll:viewer      # yes
kubectl auth can-i delete pods -n livepoll --as=system:serviceaccount:livepoll:viewer    # no
kubectl auth can-i get secrets -n livepoll --as=system:serviceaccount:livepoll:viewer    # no
kubectl get pods -n livepoll --as=system:serviceaccount:livepoll:viewer
```

**Backup and restore**:

```powershell
kubectl create job backup-now --from=cronjob/db-backup -n livepoll
kubectl logs -n livepoll job/backup-now          # shows the saved file
kubectl apply -f k8s/tools/restore-job.yaml      # restores the newest backup
kubectl logs -n livepoll job/db-restore
kubectl delete -f k8s/tools/restore-job.yaml
```

To prove it works: vote, take a backup, change your votes, restore, and the results
page goes back to the votes from the backup.

**Everyday commands**:

```powershell
kubectl get all -n livepoll
kubectl describe pod <pod-name> -n livepoll
kubectl logs -n livepoll deploy/worker -f
kubectl exec -it db-0 -n livepoll -- psql -U livepoll -d votes -c "SELECT vote, COUNT(*) FROM votes GROUP BY vote;"
kubectl get events -n livepoll --sort-by=.lastTimestamp
kubectl top pods -n livepoll
```

## 6. Measurements for the comparison table

| Measurement | How | Result |
| --- | --- | --- |
| Time to deploy the full stack | `Measure-Command { kubectl apply -f k8s/; kubectl wait --for=condition=Ready pod --all -n livepoll --timeout=300s }` | |
| Time for a deleted vote pod to be Ready again | delete it, watch with `-w`, compare timestamps | |
| RAM per pod | `kubectl top pods -n livepoll` | |
| RAM per node | `kubectl top nodes` | |

## Troubleshooting

| Problem | Cause and fix |
| --- | --- |
| `kubectl` times out on `host.docker.internal:<port>` | k3d on Windows. Create the cluster with `--api-port 127.0.0.1:6550`, or fix the existing one: `kubectl config set-cluster k3d-livepoll --server=https://127.0.0.1:<port>` |
| Pod stuck in `ErrImagePull` / `ImagePullBackOff`, and `kubectl describe pod` says `pull access denied` for `livepoll/...` | The image is not inside the cluster, so the node tried Docker Hub. Rebuild it with `--provenance=false --sbom=false`, import it again, then `kubectl rollout restart deploy/<name> -n livepoll`. Repeat the import after every rebuild |
| `k3d image import` shows `ERRO ... content digest sha256:... not found` | The image has several parts (multi-platform or build records). For app images, rebuild with `--provenance=false --sbom=false`. For `redis`/`postgres`, skip the import |
| Old pod shows `Error` after a rollout restart | Normal: it was stopped on purpose and disappears a few seconds later |
| Pod in `CreateContainerConfigError` | The Secret `livepoll-db` is missing. Create it from `.env` (step 3) |
| `vote.localhost` does not open | Check `kubectl get ingress -n livepoll`, and that nothing else on Windows uses port 80 |
| Pod `Pending` with "exceeded quota" | The ResourceQuota is full; see `kubectl describe resourcequota -n livepoll` |

## Clean up

```powershell
kubectl delete namespace livepoll       # removes the app, keeps the cluster
k3d cluster delete livepoll             # removes the whole cluster
```
