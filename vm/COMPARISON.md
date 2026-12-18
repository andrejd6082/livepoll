# VMs vs Docker vs Kubernetes - comparison table

Coordinator: Andrej Cvetkovski. Everyone measures **on the same laptop if possible** and writes the laptop
model, CPU and RAM here, because timings depend on the hardware.

Laptop used: `Dell Vostro 3520` (CPU `Intel Core i7-1255U`, RAM `16 GB`, Windows 11, VMware Workstation 25.0.0 + Vagrant 2.4.9, Docker Desktop `4.96.2`)

Measured 2026-12-03 to 2026-12-10, one stack at a time (the VMs were halted during the Docker and
Kubernetes runs). Raw output in [results/](results/): `measurements-*.md` (VMs), `docker-*.md`, `k8s-*.md`.
Kubernetes = k3d 5.9.0 (k3s v1.35.5), 1 server + 2 agents, as in `k8s/README.md`.

| Metric | VMs (Vagrant) | Docker Compose | Kubernetes |
| --- | --- | --- | --- |
| Units running the app | 3 VMs | 5 containers | 6 pods (vote ×2) on 3 nodes |
| Startup, first run (build/provision, image/box already downloaded) | 476 s (7.9 min) | 49 s (build without cache + start) | 21 s (`kubectl apply`, images already in the nodes); creating the cluster itself: 76 s |
| Startup, restart (already built) | 254 s (4.2 min) | 10 s | 6.9 s (`kubectl delete pod --all`) |
| RAM used by the whole app | 1181 MB inside the VMs (of 3072 allocated); ≈3.9 GB on the host (`vmware-vmx.exe`) | 136 MB | 255 MB in the pods; ≈1.7 GB for the 3 nodes incl. k3s, Traefik, CoreDNS |
| RAM of the vote service alone | ≈91 MB (3 gunicorn processes, RSS) | 57 MB | 57–65 MB per pod (×2) |
| Disk space | 3.02 GB (3 VM disks) + 2.28 GB box | ≈1.06 GB (5 images: app 624 MB, postgres 435 MB, redis 59 MB) | same images + 321 MB k3s node image; PVCs: 1 Gi db + 1 Gi backups |
| Time to add one more vote instance | ≈2.5 min, estimated (one more VM = ⅓ of the first run) + a load balancer we would have to add | fails: `--scale vote=2` can't bind host port 8080 twice (needs a load balancer, like the VMs) | 7.6 s (`kubectl scale --replicas=3`, Service balances automatically) |
| Recovery after a crash | systemd `Restart=always` (3.4 s) | `restart: unless-stopped` (2 s when the process exits; `docker kill` counts as a manual stop and is **not** restarted) | new pod Ready in 4 s; the other replica kept serving (1 failed request) |
| Roll back a bad change | `vagrant snapshot restore` (59 s; taking the snapshot: 134 s) | previous image tag | `kubectl rollout undo` / `helm rollback` |
| Database backup | cron + `pg_dump` on db VM | (none / manual `docker exec pg_dump`) | CronJob + PVC |

## How each number is measured

| Metric | VMs | Docker | Kubernetes |
| --- | --- | --- | --- |
| Startup, first run | `.\measure.ps1 -FirstRun` | `docker compose down -v; docker builder prune -af`, then `Measure-Command { docker compose up -d --build --wait }` | `Measure-Command { kubectl apply -f k8s/; kubectl wait --for=condition=Ready pod --all -n livepoll --timeout=300s }` |
| Startup, restart | `.\measure.ps1 -Restart` | `docker compose down`, then `Measure-Command { docker compose up -d --wait }` | `kubectl delete pod --all -n livepoll`, then the same `kubectl wait` |
| RAM | `free -m` "used" per VM, and `vmware-vmx.exe` working set on the host (`.\measure.ps1`) | `docker stats --no-stream` (sum MEM USAGE) | `kubectl top pods -n livepoll` (sum) |
| Disk | VM folders (`.\measure.ps1`) | `docker system df` / `docker images livepoll/*` | `docker images` (same images) + PVC sizes |
| Recovery | `sudo pkill -f gunicorn` → time until `/healthz` answers again | `docker kill <vote>` → `docker compose ps` | `kubectl delete pod <vote-pod>` → `kubectl get pods -w` |

## Backup: VM vs Kubernetes

| | VM (`vm/provision/db.sh`) | Kubernetes (`k8s/50-backup.yaml`) |
| --- | --- | --- |
| Scheduler | `cron` on the db VM | `CronJob` (control plane) |
| Runs as | `postgres` user, local socket, no password | separate pod, connects over the network with the Secret |
| Storage | `/var/backups/livepoll` on the same VM disk | its own PersistentVolumeClaim (1 Gi) |
| Retention | last 7 files | last 7 files |
| Tested restore | `livepoll-backup-test`: 10 votes → DELETE → 0 → restore → 10, `RESTORE OK` (2026-12-09) | 27 votes → DELETE → 0 → restore → 27 (2026-12-18) |
| Restore | `sudo livepoll-restore` | `k8s/tools/restore-job.yaml` |
| History / failures | `journalctl -t livepoll-backup` | `kubectl get jobs`, kept job history, `backoffLimit` retries |
| Weak point | backup is on the same disk as the database: losing the VM loses both (fix: copy off the VM, or a snapshot) | PVC is on the same node in a single-node cluster |
