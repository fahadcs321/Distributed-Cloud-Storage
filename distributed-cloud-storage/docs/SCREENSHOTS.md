# Screenshots to Capture for Submission

The assignment rubric asks you to clearly specify the question with each screenshot. Below is a checklist of every screenshot you should capture, organized by assignment requirement. Name the files as suggested so the grader can follow along.

## 1. Infrastructure proof — "running instance with dedicated IP address"

### Screenshot 01-vms-running.png
Terminal output of:
```bash
multipass list
```
Caption: *"5 Ubuntu 22.04 VMs running, each with its own IPv4 address."*

### Screenshot 02-inventory.png
Contents of `inventory.env`:
```bash
cat inventory.env
```
Caption: *"Dedicated IP addresses assigned to each node."*

### Screenshot 03-vm-ssh.png
SSH into one VM showing the motd:
```bash
multipass shell ceph-osd1
```
Caption: *"Logged into ceph-osd1 — confirms VM is reachable at its dedicated IP."*

## 2. Storage Layer — "Multiple storage nodes"

### Screenshot 04-osd-tree.png
```bash
multipass exec ceph-admin -- sudo ceph osd tree
```
Caption: *"9 OSDs distributed across 3 hosts — distributed object storage."*

### Screenshot 05-cluster-status.png
```bash
multipass exec ceph-admin -- sudo ceph -s
```
Caption: *"Ceph cluster healthy, 9/9 OSDs up and in."*

## 3. RAID 6 — "Dual parity, survives 2 failures"

### Screenshot 06-ec-profile.png
```bash
multipass exec ceph-admin -- sudo ceph osd erasure-code-profile get raid6-profile
```
Caption: *"Erasure coding profile: k=2 data chunks + m=2 parity chunks = RAID 6 equivalent."*

### Screenshot 07-ec-pool.png
```bash
multipass exec ceph-admin -- sudo ceph osd pool ls detail | grep -A 3 raid6
```
Caption: *"Erasure-coded pool `raid6-data` using the RAID 6 profile."*

### Screenshot 08-object-placement.png
```bash
multipass exec ceph-admin -- sudo ceph osd map raid6-data fault-tolerance-demo-XXXX
```
Caption: *"Test object's chunks placed across different hosts — satisfies `crush-failure-domain=host`."*

## 4. Monitoring — "Sensu agent-based checks"

### Screenshot 09-sensu-web-ui.png
Sensu Web UI at `http://<MONITORING_IP>:3001` → Events tab.
Caption: *"Sensu Web UI showing all 7 event-driven checks running on cluster agents."*

### Screenshot 10-sensu-agents.png
```bash
multipass exec monitoring -- sudo docker exec sensu-backend sensuctl entity list
```
Caption: *"Sensu agents registered from all cluster nodes."*

### Screenshot 11-sensu-checks.png
```bash
multipass exec monitoring -- sudo docker exec sensu-backend sensuctl check list
```
Caption: *"All 7 required checks registered: node-heartbeat, disk-usage, raid-degraded, cpu-usage, memory-usage, network-latency, parity-rebuild."*

## 5. Metrics backend — "Prometheus"

### Screenshot 12-prometheus-targets.png
Browser: `http://<MONITORING_IP>:9090/targets`
Caption: *"Prometheus scraping 9+ targets (ceph-mgr, all node_exporters, Sensu backend) — all UP."*

### Screenshot 13-prometheus-query.png
Browser: `http://<MONITORING_IP>:9090/graph`
Query: `ceph_osd_up`
Caption: *"Prometheus query showing OSD health metrics captured in time-series."*

## 6. Visualization — "Grafana dashboards"

### Screenshot 14-grafana-cluster-overview.png
Grafana → **Cluster Overview** dashboard.
Caption: *"Panel shows total capacity vs used, active nodes vs failed — matches assignment requirement."*

### Screenshot 15-grafana-performance.png
Grafana → **Performance Panel** dashboard.
Caption: *"Read/write latency trends and throughput over time."*

### Screenshot 16-grafana-reliability.png
Grafana → **Reliability Panel** dashboard.
Caption: *"RAID rebuild progress, failure events timeline, node recovery time."*

### Screenshot 17-grafana-resources.png
Grafana → **Resource Panel** dashboard.
Caption: *"CPU / memory / disk / network usage per node."*

## 7. Fault tolerance — "Survives 2 disk/node failures"

Take these during the live demo (`./06-test-fault-tolerance.sh`).

### Screenshot 18-baseline.png
Phase 1 terminal output showing original MD5 and healthy cluster.
Caption: *"Baseline: object written to EC pool, cluster HEALTH_OK."*

### Screenshot 19-first-failure.png
Phase 2 — terminal shows "MD5 MATCHES" after first OSD killed. Grafana Reliability panel in background shows non-zero degraded PGs.
Caption: *"First OSD killed — data still readable because RAID 6 still has one parity unit of protection."*

### Screenshot 20-second-failure.png
Phase 3 — the "★★★ MD5 MATCHES — data survived TWO simultaneous failures ★★★" line.
Caption: *"Second OSD killed on a different host — data still fully recoverable. Proves RAID 6 behavior."*

### Screenshot 21-recovery-in-progress.png
Phase 4 — Grafana Reliability dashboard showing `Recovering PGs` rising then falling.
Caption: *"Ceph automatically rebuilds parity across remaining OSDs after nodes return."*

### Screenshot 22-recovered.png
Phase 5 — `ceph -s` showing HEALTH_OK again.
Caption: *"Cluster fully recovered, data integrity verified end-to-end."*

## 8. Bonus items

### Screenshot 23-alertmanager.png
Browser: `http://<MONITORING_IP>:9093`
Caption: *"Alertmanager deployed for email alerting (bonus requirement)."*

### Screenshot 24-prometheus-alert-firing.png
During Phase 3, navigate to `http://<MONITORING_IP>:9090/alerts` and capture the `CephClusterDegraded` and `CephOSDDown` alerts in `FIRING` state.
Caption: *"Prometheus alert rules firing during simulated failure."*

### Screenshot 25-predictive-panel.png
Grafana → Reliability Panel → scroll to "Predictive Disk Failure" panel.
Caption: *"Bonus: disk-busy time as early-warning signal for failing drives."*

## How to organize the submission

Create a folder structure like:

```
Group-X-Assignment-3/
├── README.pdf               ← export of your README
├── code/                    ← the whole distributed-cloud-storage/ directory zipped
├── screenshots/
│   ├── 01-vms-running.png
│   ├── 02-inventory.png
│   ├── ...
│   └── 25-predictive-panel.png
├── demo-video.mp4           ← 3-5 min screen recording of the demo (optional but impressive)
└── ips-and-credentials.txt  ← so the grader can SSH in if they want to verify
```

The `ips-and-credentials.txt` file should contain:
```
Ceph Admin:   192.168.64.X   ssh ubuntu@192.168.64.X
OSD1:         192.168.64.Y   (etc.)
Grafana:      http://<MON_IP>:3000   admin / CloudAdmin2026
Sensu:        http://<MON_IP>:3001   admin / P@ssw0rd!
Ceph Dash:    https://<ADMIN_IP>:8443   admin / CloudAdmin2026
```

Both group members submit the same zip on GCR per the assignment rules.
