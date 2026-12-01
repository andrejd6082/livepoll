# Draft text for the .docx: VM section, comparison section, and presentation

Paste into the report and replace every `__` with a measured number from `vm/results/` and COMPARISON.md.

---

## X. Virtual machines (Vagrant + VirtualBox)

**Goal.** Before containerising LivePoll we deployed it the traditional way, on virtual machines,
so that every Docker and Kubernetes number has a baseline to be compared against.

**Design.** One `Vagrantfile` (`vm/Vagrantfile`) creates three Ubuntu 24.04 VMs in VirtualBox, each with
1 GB of RAM and 1 vCPU, on a private host-only network:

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

*[Screenshot: VirtualBox Manager with the LivePoll group and the 3 running VMs]*
*[Screenshot: vote page served by host "web" at 192.168.56.10:8080]*

**Administration and monitoring.** Inside a VM, the processes are monitored with `top`/`htop`,
`ps aux`, `systemctl status`, `journalctl -u vote -f` and `vmstat 1`. From the host we used the
VirtualBox performance graphs and `VBoxManage metrics`. When the gunicorn process is killed, systemd
restarts it in about __ s. This is the VM equivalent of Kubernetes restarting a pod.

*[Screenshot: htop on web, systemctl status vote, VirtualBox performance graph]*

**Snapshots.** `vagrant snapshot save web before-change` saved the VM state. We then broke the
application by deleting the vote service, and `vagrant snapshot restore web before-change` brought the whole VM
back in __ s. Snapshots are a strong rollback tool, but they work at the level of the whole machine.
A snapshot is several GB, while in Docker a rollback only needs the previous image tag.

*[Screenshot: snapshot list + app broken + app working after restore]*

**Database backup.** Cron on the db VM runs `pg_dump` every night at 02:00 and keeps the last 7 dumps
in `/var/backups/livepoll`. The restore was tested with `livepoll-backup-test`: it takes a backup,
deletes all votes, restores the dump and checks the vote count matches (output: `RESTORE OK`).

*[Screenshot: livepoll-backup-test output]*

## Y. Comparison: VMs vs containers

*(table from COMPARISON.md with the measured numbers)*

**Startup.** Creating the three VMs took __ min the first time and __ s on a restart. Docker Compose
started the same application in __ s, and Kubernetes in __ s. A VM boots a whole operating system,
while a container only starts a process on an already running kernel.

**Resources.** The VMs reserve 3 GB of RAM no matter what the app needs and actually use __ MB,
of which only about __ MB is the application itself. The rest is three copies of the Linux kernel,
systemd, cron and so on. The five containers use __ MB in total. On disk the VMs take __ GB,
compared with __ MB for the Docker images.

**Scaling and recovery.** Another vote instance on VMs means another VM (`vagrant up` of a new
machine, __ min) plus a load balancer that we would have to configure ourselves. In Docker it is
`--scale`, and Kubernetes does it automatically with the HPA in __ s. All three restart a crashed
process: systemd on the VMs, the restart policy in Docker, and the kubelet in Kubernetes.

**Backup.** Both the VM and the Kubernetes setups use the same `pg_dump` policy, so we can compare them
directly. On the VM it is a cron line next to the database, which is simple and transparent, but the dump
sits on the same disk as the data. In Kubernetes the CronJob runs in its own pod, writes to a separate
volume, keeps a history of jobs and retries automatically, but it is harder to inspect.

**Where VMs still win.** VMs give stronger isolation, because each has its own kernel. They can run any OS, and
they are easy to understand for anyone who knows Linux administration. A snapshot also captures the entire
machine state in one step.

**Conclusion.** __ (for example: for a stateless, scalable app like LivePoll, containers start
__× faster and use __× less RAM. VMs remain the right layer underneath, and in practice Kubernetes nodes are VMs.)

---

## Presentation (3 min)

| Time | Show | Say |
| --- | --- | --- |
| 0:00 | VirtualBox Manager, LivePoll group with 3 running VMs | "One Vagrantfile, three VMs, 1 GB each: web, app, db." |
| 0:30 | Browser at 192.168.56.10:8080, vote, results page at :8081 | "The app is served from the web VM, and the hostname on the page proves it." |
| 1:00 | `vagrant ssh web` → `systemctl status vote`, `journalctl -u vote -f` while voting | "Every service is a systemd unit. This is how VMs are administered." |
| 1:30 | Snapshot demo: break vote → page fails → `vagrant snapshot restore` → page works | "Rollback of a whole machine in __ seconds." |
| 2:15 | COMPARISON.md table | "VMs vs containers: __ vs __ seconds to start, __ vs __ MB RAM, __ GB vs __ MB on disk." |
| 2:50 | | "Hand-over to the next layer." |

Tip: run `vagrant up` **before** the presentation and save the snapshot in advance. Do not run a first
`vagrant up` live.
