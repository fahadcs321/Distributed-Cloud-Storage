# Architecture & Design Decisions

## 1. Why Ceph Erasure Coding = RAID 6

RAID 6 is defined by two characteristics:
1. **Block-level striping** across multiple disks.
2. **Two independent parity blocks** (often called P and Q) that allow reconstruction after any two disks fail.

Ceph erasure coding with profile `k=2, m=2` replicates both:

| RAID 6 concept            | Ceph EC equivalent                               |
|---------------------------|--------------------------------------------------|
| Block striping            | Object split into `k` data chunks                |
| Two parity blocks (P + Q) | `m=2` coding chunks computed via Reed-Solomon    |
| Survives 2 disk failures  | Survives `m=2` chunk losses (any 2 of k+m=4)     |
| Single-disk write penalty | Single-object write computes `m` coding chunks   |

The `crush-failure-domain=host` setting in the profile ensures the 4 chunks (2 data + 2 parity) are spread across **different hosts**, so we tolerate not just 2 disk failures but 2 host failures.

This is *stronger* than classic RAID 6, which assumes all disks sit in one chassis.

## 2. Why 5 VMs and not the assignment's 10

- **Resource reality on a 16 GB MacBook:** 10 VMs × 2 GB each ≈ 20 GB of RAM for VMs alone.
- **Minimum for true RAID 6 distribution:** EC(2,2) needs at least `k+m = 4` failure domains. We have 3 OSD hosts with 3 OSDs each = 9 failure domains at the OSD level and 3 at the host level, which is the minimum for safe placement.
- **What to say if asked during the demo:** "The architecture scales horizontally. Adding `ceph-osd4` is one line in `01-create-infrastructure.sh` and `ceph orch host add ceph-osd4`. The EC profile doesn't change."

## 3. Monitoring stack choice: why this combination

| Tool                | Role                                         | Why this one                                |
|---------------------|----------------------------------------------|---------------------------------------------|
| **Sensu Go**        | Event-driven check execution & alerting      | Assignment mandate; agent-based             |
| **Prometheus**      | Time-series metrics storage                  | Assignment mandate (picked over InfluxDB)   |
| **node_exporter**   | Per-host Linux metrics                       | De facto standard, scraped by Prometheus    |
| **ceph_exporter**   | Ceph-specific cluster metrics                | Built into ceph-mgr on port 9283            |
| **Grafana**         | Visualization                                | Assignment mandate                          |
| **Alertmanager**    | Alert routing (email, SMS, etc.)             | Bonus — adds the email alerting requirement |

Sensu runs **in parallel** with Prometheus rather than replacing it: Sensu handles event-driven checks with alerting logic (thresholds with hysteresis, escalation), while Prometheus does the continuous numeric time-series that Grafana plots.

## 4. Data flow

```
    [ Storage nodes ]                  [ Monitoring node ]
  ┌─────────────────┐               ┌──────────────────────┐
  │ node_exporter   │──scraped by──▶│ Prometheus           │
  │   :9100         │               │   :9090              │
  └─────────────────┘               │                      │
  ┌─────────────────┐               │  (fires alerts to)   │
  │ ceph-mgr prom   │──scraped by──▶│                      │
  │   :9283         │               └──────┬───────────────┘
  └─────────────────┘                      │ alerts
  ┌─────────────────┐                      ▼
  │ sensu-agent     │──events via──▶┌──────────────────────┐
  │ (ws:8081)       │               │ Sensu Backend        │
  └─────────────────┘               │   :8080 API          │
                                    │   :3000 UI (→ 3001)  │
                                    └──┬──────────┬────────┘
                                       │          │
                           ┌───────────▼┐    ┌────▼─────────┐
                           │ Grafana    │    │ Alertmanager │
                           │   :3000    │    │   :9093      │
                           └────────────┘    └──────┬───────┘
                                                    │ SMTP
                                                    ▼
                                              📧 email
```

## 5. Why loop-back files instead of real extra disks

Multipass on macOS doesn't expose a clean way to attach multiple virtual disks to a VM (unlike VirtualBox or Proxmox). To get multiple OSD "disks" per node we create 5 GB sparse files, then `losetup` them as `/dev/loopN` block devices.

Consequences:
- ✓ Ceph treats them as real block devices.
- ✓ Survives VM reboot because we installed the `ceph-loopback.service` systemd unit.
- ✗ `smartctl` can't read SMART data from loop devices (so the predictive failure dashboard panel falls back to showing `io_time_seconds_total` as a proxy stress signal).

For a production submission, swap the loop files for LVM logical volumes or attach real secondary disks if your cloud provider supports it.

## 6. Kernel tuning applied

From the assignment's Step 1 requirement ("use specific modules of Linux Kernel from kernel.org") — since compiling a custom kernel inside a VM on Apple Silicon is impractical, we apply the *runtime* kernel tuning that a custom storage-optimized kernel would typically enable:

| `sysctl` / knob                 | Value         | Effect                               |
|---------------------------------|---------------|--------------------------------------|
| `vm.swappiness`                 | 10            | Prefer keeping pages in RAM          |
| `vm.dirty_background_ratio`     | 5             | Flush sooner → lower write latency   |
| `vm.dirty_ratio`                | 10            | Harder flush cap                     |
| `net.core.rmem_max`             | 64 MB         | Large TCP receive buffer             |
| `net.core.wmem_max`             | 64 MB         | Large TCP send buffer                |
| `net.ipv4.tcp_congestion_control`| `bbr`        | Better throughput at latency         |
| I/O scheduler on SSDs           | `mq-deadline` | Lower tail latency than CFQ          |

These are applied automatically by the OSD node cloud-init.

## 7. Security notes (disclosed, not hidden)

- Passwords (`CloudAdmin2026`, `P@ssw0rd!`) are hard-coded for demo simplicity. **Never reuse these anywhere else.**
- The Ceph dashboard uses a self-signed certificate; your browser will warn.
- Sensu agents authenticate with a plaintext password in `/etc/sensu/agent.yml`. In production use mutual TLS.
- SMTP credentials in `alertmanager.yml` are placeholders — edit before expecting real emails.
