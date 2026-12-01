# VMs vs Docker vs Kubernetes - comparison table

Coordinator: Andrej Cvetkovski. Everyone measures **on the same laptop if possible** and writes the laptop
model, CPU and RAM here, because timings depend on the hardware.

Laptop used: `______` (CPU `______`, RAM `__ GB`, Windows 11, VirtualBox 7.x, Docker Desktop `__`)

| Metric | VMs (Vagrant) | Docker Compose | Kubernetes |
| --- | --- | --- | --- |
| Units running the app | 3 VMs | 5 containers | __ pods |
| Startup, first run (build/provision, image/box already downloaded) | __ s | __ s | __ s |
| Startup, restart (already built) | __ s | __ s | __ s |
| RAM used by the whole app | __ MB (of 3072 allocated) | __ MB | __ MB |
| RAM of the vote service alone | __ MB | __ MB | __ MB per pod |
| Disk space | __ GB (3 VM disks) + __ GB box | __ MB (images) | __ MB (images) |
| Time to add one more vote instance | __ (new VM: `vagrant up`) | __ s (`--scale vote=2`) | __ s (replicas / HPA) |
| Recovery after a crash | systemd `Restart=always` (__ s) | `restart: unless-stopped` (__ s) | pod restart (__ s) |
| Roll back a bad change | `vagrant snapshot restore` (__ s) | previous image tag | `kubectl rollout undo` / `helm rollback` |
| Database backup | cron + `pg_dump` on db VM | (none / manual `docker exec pg_dump`) | CronJob + PVC |

## How each number is measured

| Metric | VMs | Docker | Kubernetes |
| --- | --- | --- | --- |
| Startup, first run | `.\measure.ps1 -FirstRun` | `docker compose down -v; docker builder prune -af`, then `Measure-Command { docker compose up -d --build --wait }` | `Measure-Command { kubectl apply -f k8s/; kubectl wait --for=condition=Ready pod --all -n livepoll --timeout=300s }` |
| Startup, restart | `.\measure.ps1 -Restart` | `docker compose down`, then `Measure-Command { docker compose up -d --wait }` | `kubectl delete pod --all -n livepoll`, then the same `kubectl wait` |
| RAM | `free -m` "used" per VM (`.\measure.ps1`) | `docker stats --no-stream` (sum MEM USAGE) | `kubectl top pods -n livepoll` (sum) |
| Disk | VM folders (`.\measure.ps1`) | `docker system df` / `docker images livepoll/*` | `docker images` (same images) + PVC sizes |
| Recovery | `sudo pkill -f gunicorn` → `systemctl status vote` | `docker kill <vote>` → `docker compose ps` | `kubectl delete pod <vote-pod>` → `kubectl get pods -w` |

## Backup: VM vs Kubernetes

| | VM (`vm/provision/db.sh`) | Kubernetes (`k8s/50-backup.yaml`) |
| --- | --- | --- |
| Scheduler | `cron` on the db VM | `CronJob` (control plane) |
| Runs as | `postgres` user, local socket, no password | separate pod, connects over the network with the Secret |
| Storage | `/var/backups/livepoll` on the same VM disk | its own PersistentVolumeClaim (1 Gi) |
| Retention | last 7 files | last 7 files |
| Restore | `sudo livepoll-restore` | `k8s/tools/restore-job.yaml` |
| History / failures | `journalctl -t livepoll-backup` | `kubectl get jobs`, kept job history, `backoffLimit` retries |
| Weak point | backup is on the same disk as the database: losing the VM loses both (fix: copy off the VM, or a snapshot) | PVC is on the same node in a single-node cluster |
