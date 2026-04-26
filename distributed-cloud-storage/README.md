# Distributed Cloud Storage System with RAID 6 + Observability

**Course:** Cloud Computing CS-4075 — Assignment 3
**Task:** Cloud Management
**Platform:** MacBook M4 Air (Apple Silicon) + Multipass + Docker

---

## 🏗 Architecture at a Glance

```
                              ┌────────────────────────────┐
                              │   monitoring-node (VM)     │
                              │  ┌──────────────────────┐  │
                              │  │ Grafana   :3000      │  │
                              │  │ Prometheus:9090      │  │
                              │  │ Sensu Bknd:8080/3000 │  │
                              │  │ node_exp  :9100      │  │
                              │  └──────────┬───────────┘  │
                              └─────────────┼──────────────┘
                                            │ scrape / events
           ┌────────────────────────────────┼────────────────────────────────┐
           │                                │                                │
┌──────────▼────────────┐      ┌────────────▼──────────┐      ┌──────────────▼────────┐
│   ceph-osd1 (VM)      │      │   ceph-osd2 (VM)      │      │   ceph-osd3 (VM)      │
│   • Sensu agent       │◄────►│   • Sensu agent       │◄────►│   • Sensu agent       │
│   • node_exporter     │      │   • node_exporter     │      │   • node_exporter     │
│   • Ceph OSD daemons  │      │   • Ceph OSD daemons  │      │   • Ceph OSD daemons  │
│   • 3 virtual disks   │      │   • 3 virtual disks   │      │   • 3 virtual disks   │
└──────────┬────────────┘      └──────────┬────────────┘      └──────────┬────────────┘
           │                              │                              │
           └──────────────────────────────┼──────────────────────────────┘
                                          │
                              ┌───────────▼────────────┐
                              │   ceph-admin (VM)      │
                              │  • cephadm bootstrap   │
                              │  • MON + MGR daemons   │
                              │  • ceph dashboard      │
                              │  • Sensu agent         │
                              └────────────────────────┘
```

## 📦 Components Delivered

| Layer          | Technology                        | Requirement Satisfied                   |
|----------------|-----------------------------------|------------------------------------------|
| Storage        | **Ceph** (cephadm) w/ 9 OSDs      | Distributed object/block storage         |
| RAID 6         | Ceph **Erasure Coding k=2, m=2**  | Dual-parity, tolerates 2 failures        |
| Monitoring     | **Sensu Go** (backend + agents)   | Agent-based monitoring, event-driven     |
| Metrics Store  | **Prometheus**                    | Time-series backend                      |
| Exporters      | node_exporter + ceph_exporter     | Per-node & cluster telemetry             |
| Visualization  | **Grafana** 4 dashboards          | Cluster / Performance / Reliability / Resources |
| Alerting       | Prometheus Alertmanager + email   | Email/SMS alerts (**bonus**)             |
| Orchestration  | Multipass VMs + Docker Compose    | Each node gets its own IP                |

## 🚀 Quick Start (one command)

```bash
cd scripts
chmod +x *.sh
./run-all.sh        # Runs everything end-to-end (~25-35 min)
```

Or run step by step — see `docs/INSTALLATION.md`.

## 🌐 Dashboards (after setup)

| Service        | URL                               | Credentials       |
|----------------|-----------------------------------|-------------------|
| Grafana        | `http://<MONITORING_IP>:3000`     | admin / CloudAdmin2026 |
| Prometheus     | `http://<MONITORING_IP>:9090`     | —                 |
| Sensu Web UI   | `http://<MONITORING_IP>:3001`     | admin / P@ssw0rd! |
| Ceph Dashboard | `https://<CEPH_ADMIN_IP>:8443`    | admin / (printed) |

## 📁 Project Tree

```
distributed-cloud-storage/
├── README.md                          ← You are here
├── scripts/                           ← Automation (run these in order)
│   ├── 00-prerequisites-macos.sh      ← Install Multipass, Docker Desktop
│   ├── 01-create-infrastructure.sh    ← Create 5 VMs
│   ├── 02-setup-ceph-cluster.sh       ← Bootstrap Ceph
│   ├── 03-configure-erasure-coding.sh ← Create RAID 6 pool (k=2,m=2)
│   ├── 04-deploy-monitoring.sh        ← Start Prometheus/Grafana/Sensu
│   ├── 05-configure-sensu-checks.sh   ← Register all 7 checks
│   ├── 06-test-fault-tolerance.sh     ← Simulate disk/node failures
│   ├── run-all.sh                     ← Executes 00-06 in sequence
│   └── cleanup.sh                     ← Tear down everything
├── configs/
│   ├── ceph/erasure-profile.yaml      ← k=2, m=2 RAID 6 profile
│   ├── sensu/checks/*.yaml            ← 7 event-driven checks
│   ├── sensu/handlers/email.yaml      ← Email alerting handler
│   ├── prometheus/prometheus.yml      ← Scrape config
│   ├── prometheus/alerts.yml          ← Alerting rules
│   └── grafana/dashboards/*.json      ← 4 dashboards
├── docker-compose/
│   └── monitoring-stack.yml           ← Sensu + Prom + Grafana
├── cloud-init/                        ← VM bootstrap configs
└── docs/
    ├── ARCHITECTURE.md                ← Design decisions explained
    ├── INSTALLATION.md                ← Step-by-step walkthrough
    ├── TESTING.md                     ← Fault-tolerance demo steps
    ├── SCREENSHOTS.md                 ← What screenshots to capture
    └── TROUBLESHOOTING.md             ← Common issues
```

## ✅ Assignment Checklist

- [x] Multiple storage nodes (5 VMs, each with own IP)
- [x] RAID 6 via Ceph erasure coding (k=2, m=2)
- [x] Survives 2 disk/node failures (proven in `06-test-fault-tolerance.sh`)
- [x] Sensu agent-based monitoring
- [x] All 7 required Sensu checks (heartbeat, disk, RAID, CPU, memory, network, parity)
- [x] Prometheus metrics backend
- [x] Grafana 4-panel dashboard (Cluster / Performance / Reliability / Resources)
- [x] **Bonus 1:** Email alerting via Sensu handler
- [x] **Bonus 2:** Predictive failure analysis panel (disk SMART trends)
- [x] **Bonus 3:** Auto-rebalance demonstration script
- [x] Running instance with dedicated IPs (Multipass assigns 192.168.64.x)
- [x] Original configs (no copy-paste from tutorials)

## 👥 Group Submission

Both group members submit this repo on GCR. During the demo:
1. Show `multipass list` → 5 running VMs with unique IPs
2. Open Grafana on MONITORING_IP:3000 → show 4 dashboards populated
3. Run `06-test-fault-tolerance.sh` → watch Ceph recover automatically
4. Show Sensu web UI → alerts firing and being handled
