# Draft text for the .docx: VM section, comparison section, and presentation
---

## X. Virtual machines (Vagrant + VMware Workstation)

**Goal.** Before containerising LivePoll we deployed it the traditional way, on virtual machines,
so that every Docker and Kubernetes number has a baseline to be compared against.

**Design.** One `Vagrantfile` (`vm/Vagrantfile`) creates three Ubuntu 24.04 VMs in VMware Workstation 25
(the same file also works with VirtualBox), each with 1 GB of RAM and 1 vCPU, on a private host-only network:

| VM | IP | Services |
| --- | --- | --- |
| web | 192.168.56.10 | vote (Flask + gunicorn, port 8080), result (Node.js, port 8081) |
| app | 192.168.56.11 | Redis, worker |
| db | 192.168.56.12 | PostgreSQL 16 |

The split follows the classic three-tier pattern: presentation, application/queue and data. Each VM is
provisioned by a shell script (`vm/provision/web.sh`, `app.sh`, `db.sh`, plus `common.sh` for all of them)
that installs the packages, copies the application code, and registers every service as a **systemd**
unit with `Restart=always`. A single `vagrant up` gives a working application at
http://192.168.56.10:8080. The VMs find each other by name through `/etc/hosts`, which plays the role
of Docker's and Kubernetes' built-in DNS. Passwords are read from the same `.env` file that Docker uses.

*[Screenshot: VMware Workstation library with livepoll-web, livepoll-app, livepoll-db running]*
*[Screenshot: results page at 192.168.56.10:8081, "served by web"]*

**Problems on the way.** On our laptop the VMs first had no internet and `vagrant up` timed out. The cause
was VMware's unused VMnet1 network: it used the same subnet as the home Wi-Fi (192.168.88.0/24) and had
taken the router's address, 192.168.88.1, so the NAT service's traffic to the router never left the PC and
`vmnat.exe` kept crashing. Disabling VMnet1 fixed it. We also made Vagrant SSH straight to each VM's IP
instead of through VMware's port forward. Both fixes are in `vm/README.md` → Troubleshooting.

**Administration and monitoring.** Inside a VM, the processes are monitored with `top`/`htop`,
`ps aux`, `systemctl status`, `journalctl -u vote -f` and `vmstat 1`. From the host, each VM is one
`vmware-vmx.exe` process in Task Manager. The three together use ≈3.9 GB of host RAM, although
inside the VMs only 1181 MB is in use. When the gunicorn process is killed, systemd restarts it and the
page answers again after 3.4 s. This is the VM equivalent of Kubernetes restarting a pod.

*[Screenshot: htop on web, systemctl status vote, Task Manager with 3 vmware-vmx.exe]*

**Snapshots.** `vagrant snapshot save web before-change` saved the VM state (134 s). We then broke the
application by deleting the vote service, and `vagrant snapshot restore web before-change` brought the whole VM
back in 59 s. Snapshots are a strong rollback tool, but they work at the level of the whole machine.
A snapshot is several GB, while in Docker a rollback only needs the previous image tag.

*[Screenshot: snapshot list + app broken + app working after restore]*

**Database backup.** Cron on the db VM runs `pg_dump` every night at 02:00 and keeps the last 7 dumps
in `/var/backups/livepoll`. The restore was tested with `livepoll-backup-test`: it takes a backup,
deletes all votes, restores the dump and checks the vote count matches. With 10 votes it went
10 → 0 → 10 and printed `RESTORE OK`.

*[Screenshot: livepoll-backup-test output]*

## Y. Comparison: VMs vs containers

*(table from COMPARISON.md with the measured numbers)*

**Startup.** Creating the three VMs took 7.9 min the first time and 254 s on a restart. Docker Compose
built and started the same application in 49 s (10 s on a restart), and Kubernetes deployed it in 21 s
(6.9 s to recreate all pods), once the 3-node cluster existed (76 s to create). A VM boots a whole
operating system, while a container only starts a process on an already running kernel.

**Resources.** The VMs reserve 3 GB of RAM no matter what the app needs and actually use 1181 MB
(≈3.9 GB on the host), of which only about 300 MB is the application itself (node, gunicorn, worker,
Redis, PostgreSQL). The rest is three copies of the Linux kernel,
systemd, cron and so on. The five containers use 136 MB in total, and the six Kubernetes pods 255 MB
(two vote replicas), although the k3s nodes themselves add ≈1.7 GB for the control plane, Traefik and
CoreDNS. On disk the VMs take 3.0 GB (+2.3 GB box), compared with ≈1.06 GB for the five Docker images,
which Kubernetes reuses (+321 MB for the k3s node image).

**Scaling and recovery.** Another vote instance on VMs means another VM (`vagrant up` of a new
machine, ≈2.5 min) plus a load balancer that we would have to configure ourselves. Docker Compose hits the same wall:
`--scale vote=2` fails because the vote container is bound to host port 8080, which only one container
can own. Kubernetes added a third vote replica in 7.6 s, and the Service balanced traffic to it with no
extra work. All three restart a crashed process: systemd on the VMs in 3.4 s, the restart policy in Docker
in 2 s (but not after `docker kill`, which Docker treats as a deliberate stop), and Kubernetes replaced a
deleted vote pod in 4 s while the second replica kept the page up.

**Backup.** Both the VM and the Kubernetes setups use the same `pg_dump` policy, so we can compare them
directly. On the VM it is a cron line next to the database, which is simple and transparent, but the dump
sits on the same disk as the data. In Kubernetes the CronJob runs in its own pod, writes to a separate
volume, keeps a history of jobs and retries automatically, but it is harder to inspect.

**Where VMs still win.** VMs give stronger isolation, because each has its own kernel. They can run any OS, and
they are easy to understand for anyone who knows Linux administration. A snapshot also captures the entire
machine state in one step.

**Conclusion.** For a stateless, scalable app like LivePoll, containers start about 10× faster on the first
run (49 s vs 476 s) and 25× faster on a restart (10 s vs 254 s), and use about 9× less RAM (136 MB vs
1181 MB inside the VMs, and ≈3.9 GB on the host). Kubernetes costs extra RAM for its own components but is
the only option that scales and heals without manual work. VMs remain the right layer underneath: in
practice Kubernetes nodes are VMs.

---

## Presentation (3 min)

| Time | Show | Say |
| --- | --- | --- |
| 0:00 | VMware Workstation, 3 running livepoll-* VMs | "One Vagrantfile, three VMs, 1 GB each: web, app, db." |
| 0:30 | Browser at 192.168.56.10:8080, vote, results page at :8081 | "The app is served from the web VM, and the hostname on the page proves it." |
| 1:00 | `vagrant ssh web` → `systemctl status vote`, `journalctl -u vote -f` while voting | "Every service is a systemd unit. This is how VMs are administered." |
| 1:30 | Snapshot demo: break vote → page fails → `vagrant snapshot restore` → page works | "Rollback of a whole machine in 59 seconds." |
| 2:15 | COMPARISON.md table | "VMs vs containers: 476 vs 49 seconds to start, 1181 vs 136 MB RAM, 3 GB vs 1 GB on disk." |
| 2:50 | | "Hand-over to the next layer." |

Tip: run `vagrant up` **before** the presentation and save the snapshot in advance. Do not run a first
`vagrant up` live.
