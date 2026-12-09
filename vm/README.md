# LivePoll on virtual machines (Vagrant + VirtualBox or VMware Workstation)

Owner: Andrej Cvetkovski. Three VMs from one `Vagrantfile`. This is the baseline that the
Docker and Kubernetes numbers are compared against (see [COMPARISON.md](COMPARISON.md)).

| VM | IP | Runs | systemd units | RAM |
| --- | --- | --- | --- | --- |
| web | 192.168.56.10 | vote (:8080), result (:8081) | `vote`, `result` | 1 GB |
| app | 192.168.56.11 | Redis, worker | `redis-server`, `worker` | 1 GB |
| db | 192.168.56.12 | PostgreSQL 16, nightly backup | `postgresql`, `cron` | 1 GB |

Base box: `bento/ubuntu-24.04` (Python 3.12 and PostgreSQL 16 come with Ubuntu; Node.js 20 comes from NodeSource).

```
vm/
  Vagrantfile            3 VMs, private network 192.168.56.10-12
  provision/common.sh    every VM: /etc/hosts, htop/sysstat, livepoll user, /etc/livepoll/livepoll.env
  provision/db.sh        PostgreSQL, role + database, pg_dump cron, restore scripts
  provision/app.sh       Redis + worker.service
  provision/web.sh       vote.service (gunicorn) + result.service (node), health check
  measure.ps1            numbers for the comparison table -> vm/results/
```

## 1. Setup (Windows)

1. Check that virtualization is on: Task Manager → Performance → CPU → "Virtualization: Enabled".
   If it is off, enable Intel VT-x / AMD-V (SVM) in the BIOS.
2. Install the tools (PowerShell, then restart the laptop). Pick **one** hypervisor:
   - **VirtualBox**:
     ```powershell
     winget install Oracle.VirtualBox Hashicorp.Vagrant Git.Git Docker.DockerDesktop
     ```
   - **VMware Workstation** (already installed): Vagrant, plus the VMware plugin and its helper service
     ([Vagrant VMware Utility](https://developer.hashicorp.com/vagrant/install/vmware) MSI):
     ```powershell
     winget install Hashicorp.Vagrant Git.Git Docker.DockerDesktop
     # install vagrant-vmware-utility_<ver>_windows_amd64.msi from releases.hashicorp.com/vagrant-vmware-utility
     vagrant plugin install vagrant-vmware-desktop
     ```
   The `Vagrantfile` has both providers. Vagrant uses the first one that is installed (VirtualBox,
   then VMware). To pick one explicitly: `vagrant up --provider vmware_desktop`.
3. Start:
   ```powershell
   git clone https://github.com/andrejd6082/livepoll.git
   cd livepoll
   git checkout vm
   copy .env.example .env      # optional: your own passwords (otherwise .env.example is used)
   cd vm
   vagrant up                  # first run: downloads the box (~0.5-1 GB) and provisions db, app, web
   ```
4. Open **http://192.168.56.10:8080** (vote) and **http://192.168.56.10:8081** (results).
   The page shows `web` as the host that served it.

Daily commands:

```powershell
vagrant status                 # state of the 3 VMs
vagrant ssh web                # shell inside a VM
vagrant halt                   # stop all (votes are kept)
vagrant up                     # start again (no re-provisioning)
vagrant provision web          # re-run web.sh after changing vote/ or result/ code
vagrant destroy -f             # delete all 3 VMs
```

### Troubleshooting on Windows

- **Hyper-V / Docker Desktop**: with WSL2 or Hyper-V on, VirtualBox 7 still runs, but through the
  Windows hypervisor (a green turtle icon in the VM window), and it is slower. That is fine for
  this project, but keep it in mind when you compare the timings. Do not turn Hyper-V off, because
  Docker Desktop needs it.
- **"VERR_VMX_NO_VMX" / "VT-x is not available"**: virtualization is off in the BIOS.
- **Host-only network error on `vagrant up`**: VirtualBox → File → Tools → Network Manager → check that
  the host-only adapter is 192.168.56.1/24, or run `vagrant reload`.
- **VMware: VMs have no internet (`Temporary failure resolving ...` during provisioning), or
  `VMware NAT Service` keeps stopping**: check that no VMware network uses the same subnet as your
  Wi-Fi. Our laptop's Wi-Fi was 192.168.88.0/24 with the router at 192.168.88.1, and VMware's
  unused VMnet1 had taken 192.168.88.1 too, so NAT/DNS traffic for the router never left the PC and
  `vmnat.exe` crashed. Fix (admin PowerShell), then `vagrant destroy -f; vagrant up`:
  ```powershell
  Disable-NetAdapter -Name "VMware Network Adapter VMnet1" -Confirm:$false   # LivePoll uses VMnet8 + VMnet2 only
  Restart-Service "VMware NAT Service" -Force
  ```
  (Or move VMnet1 to another subnet in VMware → Edit → Virtual Network Editor.)
- **VMware: `Timed out while waiting for the machine to boot`**: the Vagrantfile already avoids this
  by SSHing straight to the VM's IP (`ssh_info_public`) instead of VMware's 127.0.0.1:2222 forward.
- **VMware: browser can't reach 192.168.56.10**: the host side of the private network needs
  192.168.56.1. If `ipconfig` shows 169.254.x.x for VMnet2, run (admin):
  `netsh interface ip set address name="VMware Network Adapter VMnet2" static 192.168.56.1 255.255.255.0`
- **`$'\r': command not found`** inside a VM: a script was checked out with Windows line endings.
  `.gitattributes` forces LF. Run `git rm --cached -r . ; git reset --hard` to re-checkout.
- **Port in use / app not reachable**: `vagrant ssh web -c "systemctl status vote result"`.

## 2. Process monitoring inside a VM

```bash
vagrant ssh web
top                                # or htop (installed): CPU and RAM per process
ps aux --sort=-%mem | head         # biggest processes
systemctl status vote result       # service state, PID, memory, last log lines
journalctl -u vote -f              # live log of the vote service (gunicorn access log)
journalctl -u result -f
vmstat 1                           # CPU / memory / IO every second
free -m                            # RAM used by the VM
```

On `app`: `systemctl status redis-server worker`, `journalctl -u worker -f` (shows "Processed vote ...").
On `db`: `systemctl status postgresql`, `sudo -u postgres psql votes -c "SELECT vote, count(*) FROM votes GROUP BY vote"`.

**Self-healing demo** (the systemd equivalent of a restarted pod):

```bash
vagrant ssh web -c "sudo pkill -f gunicorn; sleep 3; systemctl status vote --no-pager | head -5"
```

## 3. VM monitoring from the host

- VirtualBox Manager → select a VM → **Performance** graphs, or run the VM window → *Machine → Session Information → Performance Monitor*.
- Command line:
  ```powershell
  VBoxManage list runningvms
  VBoxManage metrics setup --period 1 --samples 5 livepoll-web
  VBoxManage metrics query livepoll-web CPU/Load/User,RAM/Usage/Used,Guest/RAM/Usage/Free
  ```
  (If `VBoxManage` is not on PATH: `& "C:\Program Files\Oracle\VirtualBox\VBoxManage.exe" ...`)
- **VMware Workstation**: the VMs appear in the Library as `livepoll-web/app/db` (File → Scan for Virtual
  Machines → `vm\.vagrant` if they are missing). Each running VM is one `vmware-vmx.exe` process in
  Task Manager, which is the host-side RAM/CPU of that VM. Command line:
  ```powershell
  & "C:\Program Files (x86)\VMware\VMware Workstation\vmrun.exe" list
  ```

## 4. Snapshots (presentation demo)

```powershell
vagrant snapshot save web before-change        # 1. save
vagrant ssh web -c "sudo systemctl disable --now vote && sudo rm -rf /opt/livepoll/vote"   # 2. break it
# http://192.168.56.10:8080 no longer answers
vagrant snapshot restore web before-change     # 3. restore (VM goes back in time, app works again)
vagrant snapshot list web
vagrant snapshot delete web before-change
```

Snapshot all three at once: `vagrant snapshot save before-change` (without a VM name).

## 5. Database backup (cron + pg_dump) and a tested restore

`db.sh` sets up:

| What | Where |
| --- | --- |
| Nightly backup at 02:00, keeps the last 7 | `/etc/cron.d/livepoll-backup` → `/usr/local/bin/livepoll-backup` |
| Backup files | `/var/backups/livepoll/votes-YYYYMMDD-HHMMSS.sql` |
| Restore (newest or a chosen file) | `sudo livepoll-restore [file]` |
| Backup log | `journalctl -t livepoll-backup` |

Tested restore (vote a few times first):

```powershell
vagrant ssh db -c "sudo livepoll-backup-test"
```

This runs a backup, deletes all votes, restores the dump and checks the vote count matches.
It prints `RESTORE OK` if it worked. Manual version:

```bash
vagrant ssh db
sudo livepoll-backup
ls -lh /var/backups/livepoll
sudo -u postgres psql votes -c "DELETE FROM votes"     # the "accident"
sudo livepoll-restore                                  # newest backup
```

The Kubernetes version (`k8s/50-backup.yaml`) uses the same policy: the same `pg_dump --clean --if-exists`,
the same time and keeping the last 7. That makes the two easy to compare. See [COMPARISON.md](COMPARISON.md).

## 6. Measurements for the comparison table

```powershell
cd vm
.\measure.ps1 -FirstRun    # time of a first vagrant up (destroys the VMs first!), then RAM/disk/metrics
.\measure.ps1 -Restart     # time of vagrant up after vagrant halt
.\measure.ps1              # only RAM per VM (free -m), biggest processes, disk size, host metrics
```

Each run writes `vm/results/measurements-<date>.md`. Copy the numbers into [COMPARISON.md](COMPARISON.md).
For the very first run (box download included), use `Measure-Command { vagrant up }` on a fresh laptop.
