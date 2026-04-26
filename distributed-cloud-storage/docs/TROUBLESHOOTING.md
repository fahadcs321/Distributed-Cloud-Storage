# Troubleshooting Guide

Common issues and fixes, roughly in the order you might encounter them.

## Multipass

### "launch failed: Remote 22.04 is not a valid release"

Your Multipass image cache is stale.

```bash
multipass find
multipass purge
```

### VM stuck in `Starting` state for 5+ minutes

```bash
multipass stop <vm-name>
multipass start <vm-name>
# If still stuck:
multipass delete --purge <vm-name>
# and re-run 01-create-infrastructure.sh
```

### "hyperkit" errors on older macOS

```bash
multipass set local.driver=qemu
multipass restart --all
```

### Multipass VMs have no internet

Usually a macOS firewall issue. In System Settings → Network → Firewall, ensure Multipass is allowed. Or:

```bash
sudo pkill -HUP multipassd
```

## Ceph bootstrap

### `cephadm bootstrap` fails with "host already in use"

Cluster from a previous run is still in `/var/lib/ceph`:

```bash
multipass exec ceph-admin -- sudo cephadm rm-cluster --force --fsid "$(multipass exec ceph-admin -- sudo cat /var/lib/ceph/*/ceph.conf 2>/dev/null | head -1)" --zap-osds
```

Or nuclear option — re-launch just that VM:

```bash
multipass delete --purge ceph-admin
# then re-run 01 (it will skip existing OSD VMs) and 02
```

### OSDs won't come up — `ceph orch device ls` shows no devices

This is the most common problem on Apple Silicon. Ceph 18 sometimes refuses loop devices. **LVM workaround:**

```bash
for osd in ceph-osd1 ceph-osd2 ceph-osd3; do
    multipass exec $osd -- sudo bash -c '
        for f in /var/lib/ceph-disks/*.img; do
            LOOP=$(losetup -j $f | cut -d: -f1)
            [ -z "$LOOP" ] && LOOP=$(losetup -f --show $f)
            VG="ceph-$(basename $f .img)"
            pvcreate -ff -y "$LOOP" 2>/dev/null || true
            vgcreate "$VG" "$LOOP"  2>/dev/null || true
            lvcreate -l 100%FREE -n data "$VG" 2>/dev/null || true
        done
    '
done

# Then retry
multipass exec ceph-admin -- sudo ceph orch apply osd --all-available-devices
```

### "1 slow ops" or clock skew warnings

```bash
for vm in ceph-admin ceph-osd1 ceph-osd2 ceph-osd3 monitoring; do
    multipass exec $vm -- sudo chronyc -a makestep
done
sleep 10
multipass exec ceph-admin -- sudo ceph -s
```

### MON running but MGR missing Prometheus module

```bash
multipass exec ceph-admin -- sudo ceph mgr module enable prometheus --force
multipass exec ceph-admin -- sudo ceph mgr module ls | grep prometheus
# Should be under 'always_on_modules' or 'enabled_modules'
```

## Docker Compose / Monitoring stack

### `docker compose` not found on monitoring VM

```bash
multipass exec monitoring -- sudo curl -L "https://github.com/docker/compose/releases/latest/download/docker-compose-linux-aarch64" -o /usr/local/bin/docker-compose
multipass exec monitoring -- sudo chmod +x /usr/local/bin/docker-compose
```

Then re-run `04-deploy-monitoring.sh`.

### Prometheus targets all show DOWN

Firewall inside the VM:

```bash
multipass exec ceph-osd1 -- sudo ufw status
# If active:
multipass exec ceph-osd1 -- sudo ufw allow 9100/tcp
```

Or test reachability manually:

```bash
source inventory.env
curl http://${CEPH_OSD1_IP}:9100/metrics | head -5
```

### Grafana shows "No data" in every panel

Likely Prometheus isn't scraping yet:

```bash
# From monitoring VM
multipass exec monitoring -- curl -s http://localhost:9090/api/v1/targets | jq '.data.activeTargets[] | {job: .labels.job, health: .health}'
```

Every target should be `"up"`. If they're `"unknown"`, give it 60 more seconds.

### Grafana login not accepting `admin / CloudAdmin2026`

Reset:

```bash
multipass exec monitoring -- sudo docker exec -it grafana grafana-cli admin reset-admin-password CloudAdmin2026
```

## Sensu

### "sensu-backend: connection refused" when running sensuctl

The backend takes ~30 seconds after container start before it's ready. Wait a bit, then:

```bash
multipass exec monitoring -- sudo docker logs sensu-backend --tail 50
```

### Checks aren't running on agents

Verify the agent connected to the backend:

```bash
multipass exec monitoring -- sudo docker exec sensu-backend sensuctl entity list
```

All 4 agents (ceph-admin, osd1/2/3) should appear. If one is missing:

```bash
multipass exec <missing-vm> -- sudo systemctl status sensu-agent
multipass exec <missing-vm> -- sudo journalctl -u sensu-agent --tail 30
```

Usual fix: agent can't reach backend on `:8081`. Make sure `MONITORING_IP` in `/etc/sensu/agent.yml` matches the current IP (it can change if the VM is rebooted).

### Checks 03 and 07 (RAID / parity) only show "Unknown"

They run on `ceph-admin` and need sudo for the `ceph` CLI. Re-run this section of `05-configure-sensu-checks.sh`:

```bash
multipass exec ceph-admin -- sudo bash -c "
    echo 'sensu ALL=(ALL) NOPASSWD: /usr/bin/ceph' > /etc/sudoers.d/sensu-ceph
    chmod 440 /etc/sudoers.d/sensu-ceph
"
multipass exec ceph-admin -- sudo systemctl restart sensu-agent
```

## Performance issues on your Mac

### Fans spinning, system sluggish

You're probably RAM-starved. Reduce VM sizes:

Edit `scripts/01-create-infrastructure.sh`:

```bash
OSD_MEM=1500M     # was 2G
MON_MEM=2G        # was 3G
ADMIN_MEM=1500M   # was 2G
```

Then `./cleanup.sh && ./run-all.sh`.

### Disk filling up on the Mac host

Each VM's disk image is stored in `/var/root/Library/Application Support/multipassd/`. Clean up with:

```bash
./cleanup.sh                         # remove our VMs
multipass purge                      # reclaim space from deleted VMs
```

## Complete reset

If everything is a mess:

```bash
cd scripts
./cleanup.sh    # destroy VMs
multipass purge
# Remove inventory and retry:
rm -f ../inventory.env
./run-all.sh
```

## Still stuck?

1. Capture logs: `multipass exec <vm> -- sudo journalctl --since "10 minutes ago" > /tmp/logs.txt`
2. Ceph log: `multipass exec ceph-admin -- sudo ceph log last 50`
3. Docker logs: `multipass exec monitoring -- sudo docker compose -f /opt/monitoring/docker-compose.yml logs --tail 100`
