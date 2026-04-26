# Installation Walkthrough

Complete step-by-step guide for running the assignment on a MacBook M4 Air.

## 0 · Hardware check

| Resource | Minimum | Recommended |
|----------|---------|-------------|
| RAM      | 16 GB   | 24 GB+      |
| Disk free| 60 GB   | 100 GB      |
| macOS    | 13+     | 14+         |
| CPU      | M1/M2/M3/M4 | M3/M4   |

If you only have 16 GB, close Chrome, Slack, and other memory hogs before starting.

## 1 · Clone and enter the project

```bash
cd ~/Desktop
# (extract the zip or copy the distributed-cloud-storage folder here)
cd distributed-cloud-storage
chmod +x scripts/*.sh
```

## 2 · Install prerequisites (one-time, ~5 min)

```bash
cd scripts
./00-prerequisites-macos.sh
```

This installs Homebrew, Multipass, Docker Desktop, and helper CLIs (`jq`, `yq`, `wget`).

**After Docker Desktop installs, open it once to accept the license,** then continue.

## 3 · Create the 5 VMs (~8-12 min)

```bash
./01-create-infrastructure.sh
```

What happens:
- Five Ubuntu 22.04 VMs launch in Multipass (`ceph-admin`, `ceph-osd1/2/3`, `monitoring`)
- Each OSD node gets three 5 GB loop-back files attached as `/dev/loopN` (nine OSDs total)
- Kernel tuning is applied for distributed storage (I/O scheduler, TCP buffers, BBR)
- SSH trust set up from `ceph-admin` to the OSD nodes
- `/etc/hosts` populated on every VM so hostnames resolve
- IPs saved to `../inventory.env`

Verify:

```bash
multipass list
source ../inventory.env && env | grep _IP
```

You should see 5 VMs in `Running` state.

## 4 · Deploy Ceph (~5-8 min)

```bash
./02-setup-ceph-cluster.sh
```

Under the hood:
- `cephadm bootstrap` on ceph-admin creates MON + MGR daemons
- OSD hosts are joined to the cluster
- All 9 loop-back devices are claimed as OSDs
- Ceph Prometheus module is enabled on `:9283`

Verify:

```bash
multipass exec ceph-admin -- sudo ceph -s
multipass exec ceph-admin -- sudo ceph osd tree
```

You want to see `9 osds: 9 up, 9 in` and `HEALTH_OK` (or `HEALTH_WARN` with only benign warnings about clock skew).

## 5 · Configure RAID 6 equivalent (~1 min)

```bash
./03-configure-erasure-coding.sh
```

Creates the `k=2, m=2` erasure-coded pool `raid6-data`, a companion `raid6-metadata` replicated pool, and a 10 GB test RBD image.

Verify the pool:

```bash
multipass exec ceph-admin -- sudo ceph osd pool ls detail | grep raid6
multipass exec ceph-admin -- sudo ceph osd erasure-code-profile get raid6-profile
```

## 6 · Deploy monitoring (~5 min)

```bash
./04-deploy-monitoring.sh
```

- Starts Docker Compose stack on the monitoring VM (Prometheus, Grafana, Sensu backend, Alertmanager, node_exporter)
- Installs node_exporter on ceph-admin (the OSD nodes already got it via cloud-init)
- Installs Sensu Go agent on every VM, pointing at the backend

Verify by opening in your browser:

```
http://<MONITORING_IP>:3000   (Grafana)
http://<MONITORING_IP>:9090   (Prometheus)
http://<MONITORING_IP>:3001   (Sensu Web UI)
```

The IPs are in `inventory.env`. Grafana credentials: `admin / CloudAdmin2026`.

## 7 · Register Sensu checks (~1 min)

```bash
./05-configure-sensu-checks.sh
```

Registers all 7 event-driven checks on the backend. In the Sensu Web UI you should see them firing at their defined intervals.

## 8 · Explore dashboards

Open Grafana → hamburger menu → **Dashboards** → **Distributed Storage** folder:

1. **Cluster Overview** — storage utilization, active OSDs, failed nodes, cluster health
2. **Performance Panel** — read/write latency, throughput, IOPS
3. **Reliability Panel** — RAID rebuild progress, degraded PGs, failure timeline
4. **Resource Panel** — CPU/memory/disk/network per node

Give them 2-3 minutes to populate with data.

## 9 · Run the fault-tolerance demo

```bash
./06-test-fault-tolerance.sh
```

Interactive — hit ENTER between phases. Pairs beautifully with the Reliability dashboard open in another window during the demo.

## 10 · Clean up when done

```bash
./cleanup.sh
```

## Troubleshooting quick reference

| Symptom | Fix |
|---------|-----|
| `multipass: command not found` | Restart terminal after Homebrew install |
| VMs stuck in `Starting` | `multipass stop <vm> && multipass start <vm>` |
| Docker not running on monitoring | `multipass exec monitoring -- sudo systemctl start docker` |
| Ceph OSD count is 0 | Loop devices didn't attach — reboot the OSD VM: `multipass restart ceph-osd1` |
| Grafana shows "No data" | Wait 2 more minutes, then check `http://<IP>:9090/targets` — all should be `UP` |
| `cephadm` rejects loop devices | See `TROUBLESHOOTING.md` → "LVM workaround" |

See `TROUBLESHOOTING.md` for detailed recovery procedures.
