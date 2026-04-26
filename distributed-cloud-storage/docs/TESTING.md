# Testing & Demo Guide

This document describes how to run, verify, and *demo* the fault-tolerant distributed storage system.

## Quick verification (5 minutes after setup)

Run these one at a time — each should produce healthy output.

### 1. All VMs running

```bash
multipass list
```

Expect 5 rows in `Running` state.

### 2. Ceph cluster is healthy

```bash
multipass exec ceph-admin -- sudo ceph -s
```

Look for:
- `cluster: health: HEALTH_OK` (or `HEALTH_WARN` only with clock skew)
- `services: osd: 9 osds: 9 up, 9 in`
- `pools: 3 pools` (at least `raid6-data`, `raid6-metadata`, and the default `.mgr`)

### 3. Erasure coding is active

```bash
multipass exec ceph-admin -- sudo ceph osd pool get raid6-data erasure_code_profile
multipass exec ceph-admin -- sudo ceph osd erasure-code-profile get raid6-profile
```

Should show `k=2`, `m=2`, `technique=reed_sol_van`, `crush-failure-domain=host`.

### 4. Prometheus is scraping everything

Open `http://<MONITORING_IP>:9090/targets`. All targets must be **UP**:
- `prometheus` (1 target)
- `ceph` (1 target — ceph-admin:9283)
- `node-exporter` (5 targets — all VMs)
- `sensu-backend` (1 target)

### 5. Grafana dashboards have data

Open Grafana → **Dashboards → Distributed Storage**. All four dashboards should show non-empty charts. If a panel says "No data", wait 30 more seconds and refresh.

### 6. Sensu is running all 7 checks

Open `http://<MONITORING_IP>:3001` → **Events** tab. You should see events from the 7 checks, mostly in OK (green) status. Click any event to see its output and history.

## The live demo (5-7 minutes, perfect for your presentation)

### Setup — do this BEFORE the demo

1. Open three browser windows/tabs side by side:
   - **Window A:** Grafana → Reliability Panel (set auto-refresh to 5 s)
   - **Window B:** Sensu Web UI → Events tab
   - **Window C:** Grafana → Cluster Overview
2. Open a terminal large enough to read from across the room.
3. `cd` into the `scripts/` directory.

### The demo

Run:

```bash
./06-test-fault-tolerance.sh
```

The script has 5 phases and pauses for ENTER between each.

#### Phase 1 — Baseline (30 seconds)

Talk track:

> "This is the cluster at steady state. We have 9 OSDs across 3 hosts forming one distributed pool with RAID 6 equivalent protection via k=2, m=2 erasure coding. I've just written a 50 MB test object to the pool. Watch the Reliability dashboard."

Point out: Cluster Overview shows `HEALTH_OK`, 9 active OSDs, 0 failed nodes.

#### Phase 2 — First failure (1 minute)

Press ENTER. Talk track:

> "I'm going to mark one OSD as down and out. In classic RAID 5 this would already be risky — any further failure means data loss. In RAID 6 we still have one parity unit of protection. Watch the Reliability dashboard — you should see Degraded PGs climb to non-zero."

Expected:
- Cluster Overview → `HEALTH_WARN`, Failed OSDs: 1
- Reliability → Degraded PGs > 0
- Sensu UI → `ceph-raid-degraded` check flips to WARNING (yellow)
- MD5 check: ★ still matches → **zero data loss**

#### Phase 3 — Second failure (1 minute)

Press ENTER. Talk track:

> "Now the scary one: I'm taking down a second OSD on a *different host*. This is the absolute limit of RAID 6. Any third failure would cause data loss. But with 2 failures, data should still be fully readable from the surviving chunks."

Expected:
- Reliability → 2 failed OSDs, Degraded PGs still higher
- Sensu UI → critical events
- MD5 check: ★★★ **still matches**

This is the money shot — read out loud: "MD5 matches, data survived two simultaneous failures."

#### Phase 4 — Auto-recovery (2 minutes)

Press ENTER. Talk track:

> "Now I'm bringing the two failed OSDs back. Ceph will re-admit them and rebalance the parity chunks across all OSDs automatically — no manual intervention."

Expected:
- Reliability → Recovering PGs count spikes, then drops to 0
- Cluster Overview → eventually returns to `HEALTH_OK`
- Sensu → alerts auto-resolve

#### Phase 5 — Final integrity check

Press ENTER. Script prints "Data integrity verified end-to-end."

### Screenshots to capture during the demo

| # | What | When |
|---|------|------|
| 1 | `multipass list` output | Before starting — proves 5 VMs with dedicated IPs |
| 2 | Cluster Overview — steady state | Phase 1 |
| 3 | Reliability Panel — degraded PGs visible | Phase 2 |
| 4 | Reliability Panel — 2 OSDs failed | Phase 3 |
| 5 | Terminal with "MD5 MATCHES — data survived TWO simultaneous failures" | Phase 3 |
| 6 | Reliability Panel — recovery in progress | Phase 4 |
| 7 | Sensu Web UI — event history showing fire + resolve | Phase 4 |
| 8 | Cluster Overview — back to HEALTH_OK | Phase 5 |
| 9 | Performance Panel — latency/throughput over the whole demo | End |
| 10 | Resource Panel — CPU/memory spikes during rebuild | End |

## Additional tests you can run

### Test A: Real load

On the monitoring VM or any node:

```bash
multipass exec ceph-admin -- sudo rados bench -p raid6-data 30 write --no-cleanup
multipass exec ceph-admin -- sudo rados bench -p raid6-data 30 seq
multipass exec ceph-admin -- sudo rados bench -p raid6-data 30 rand
```

Then watch the Performance dashboard for real throughput/latency numbers.

### Test B: Disk usage alert

Fill up a disk on `ceph-osd1` to trigger the 80% warning check:

```bash
multipass exec ceph-osd1 -- sudo dd if=/dev/zero of=/tmp/fill.bin bs=1M count=10000
```

Within 30 seconds the `disk-usage-threshold` check should fire in Sensu. `rm` the file to clear the alert.

### Test C: CPU stress alert

```bash
multipass exec ceph-osd2 -- bash -c "yes > /dev/null & yes > /dev/null & yes > /dev/null &"
```

CPU will go to ~100%; within 30s the `cpu-usage-threshold` check fires in Sensu. Kill with:

```bash
multipass exec ceph-osd2 -- pkill yes
```

### Test D: Network latency alert

On a node, impose artificial latency via `tc`:

```bash
multipass exec ceph-osd3 -- sudo tc qdisc add dev ens3 root netem delay 80ms
```

`network-latency-spike` check fires. Remove:

```bash
multipass exec ceph-osd3 -- sudo tc qdisc del dev ens3 root
```
