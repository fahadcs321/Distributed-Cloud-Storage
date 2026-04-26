#!/bin/bash
# =============================================================================
# 01-create-infrastructure.sh
# Creates 5 Ubuntu 22.04 VMs using Multipass for the distributed storage cluster:
#   - ceph-admin   (MON + MGR)
#   - ceph-osd1/2/3 (each with 3 x 5GB virtual disks for OSDs)
#   - monitoring   (hosts Sensu backend + Prometheus + Grafana)
# =============================================================================
set -e

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; BLUE='\033[0;34m'; NC='\033[0m'
log()    { echo -e "${GREEN}[+]${NC} $1"; }
info()   { echo -e "${BLUE}[i]${NC} $1"; }
warn()   { echo -e "${YELLOW}[!]${NC} $1"; }
err()    { echo -e "${RED}[✗]${NC} $1"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
CLOUD_INIT_DIR="${PROJECT_DIR}/cloud-init"

# -----------------------------------------------------------------------------
# VM Specifications — tuned for 16 GB MacBook. Bump up if you have 24+ GB.
# -----------------------------------------------------------------------------
UBUNTU_VERSION="22.04"            # LTS, well supported on ARM64
ADMIN_CPU=2;     ADMIN_MEM=1500M;    ADMIN_DISK=12G
OSD_CPU=2;       OSD_MEM=1500M;      OSD_DISK=12G
OSDS_PER_NODE=2
OSD_EXTRA_DISK_GB=4
MON_CPU=2;       MON_MEM=2G;      MON_DISK=12G

VMS=("ceph-admin" "ceph-osd1" "ceph-osd2" "ceph-osd3" "monitoring")

# -----------------------------------------------------------------------------
log "=== Creating distributed cloud storage infrastructure ==="

# Sanity
if ! command -v multipass &>/dev/null; then
    err "Multipass not installed. Run 00-prerequisites-macos.sh first."
    exit 1
fi

# -----------------------------------------------------------------------------
# 1. Launch VMs
# -----------------------------------------------------------------------------
info "Checking existing VMs..."
EXISTING=$(multipass list --format json 2>/dev/null | jq -r '.list[].name' || true)

launch_vm() {
    local name="$1" cpu="$2" mem="$3" disk="$4" cloud_init="$5"
    if echo "$EXISTING" | grep -qx "$name"; then
        warn "VM '$name' already exists — skipping create"
        return
    fi
    log "Launching $name (cpu=$cpu, mem=$mem, disk=$disk)..."
    multipass launch "$UBUNTU_VERSION" \
        --name "$name" \
        --cpus "$cpu" \
        --memory "$mem" \
        --disk "$disk" \
        --cloud-init "$cloud_init" \
        --timeout 600
}

launch_vm "ceph-admin"  "$ADMIN_CPU" "$ADMIN_MEM" "$ADMIN_DISK" "${CLOUD_INIT_DIR}/admin-node.yaml"
launch_vm "ceph-osd1"   "$OSD_CPU"   "$OSD_MEM"   "$OSD_DISK"   "${CLOUD_INIT_DIR}/osd-node.yaml"
launch_vm "ceph-osd2"   "$OSD_CPU"   "$OSD_MEM"   "$OSD_DISK"   "${CLOUD_INIT_DIR}/osd-node.yaml"
launch_vm "ceph-osd3"   "$OSD_CPU"   "$OSD_MEM"   "$OSD_DISK"   "${CLOUD_INIT_DIR}/osd-node.yaml"
launch_vm "monitoring"  "$MON_CPU"   "$MON_MEM"   "$MON_DISK"   "${CLOUD_INIT_DIR}/monitor-node.yaml"

# -----------------------------------------------------------------------------
# 2. Wait for cloud-init to finish on every VM
# -----------------------------------------------------------------------------
log "Waiting for cloud-init to complete on all VMs..."
for vm in "${VMS[@]}"; do
    info "  - $vm"
    for _ in {1..60}; do
        if multipass exec "$vm" -- test -f /tmp/cloud-init-done 2>/dev/null; then
            log "    $vm ready"
            break
        fi
        sleep 5
    done
done

# -----------------------------------------------------------------------------
# 3. Attach extra virtual disks to each OSD node (for Ceph OSDs = RAID 6 bricks)
#    Multipass doesn't natively support adding disks on macOS, so we simulate
#    3 OSDs per node using loop-back disk images stored INSIDE each VM.
# -----------------------------------------------------------------------------
log "Creating loop-back disks on OSD nodes (3 x ${OSD_EXTRA_DISK_GB}GB each)..."
for osd_node in ceph-osd1 ceph-osd2 ceph-osd3; do
    info "Provisioning $OSDS_PER_NODE disks on $osd_node..."
    multipass exec "$osd_node" -- sudo bash -c "
        mkdir -p /var/lib/ceph-disks
        for i in \$(seq 1 ${OSDS_PER_NODE}); do
            if [ ! -f /var/lib/ceph-disks/osd\$i.img ]; then
                truncate -s ${OSD_EXTRA_DISK_GB}G /var/lib/ceph-disks/osd\$i.img
                LOOP=\$(losetup -f --show /var/lib/ceph-disks/osd\$i.img)
                echo \"osd\$i -> \$LOOP\"
            fi
        done
        # Persist loop setup in systemd for reboot survival
        cat > /etc/systemd/system/ceph-loopback.service <<EOF
[Unit]
Description=Attach Ceph OSD loop-back disks
Before=docker.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/bash -c 'for f in /var/lib/ceph-disks/osd*.img; do losetup -f \$f; done'
[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        systemctl enable ceph-loopback.service
    "
done

# -----------------------------------------------------------------------------
# 4. Collect IPs and write inventory file
# -----------------------------------------------------------------------------
log "Collecting VM IP addresses..."
INVENTORY="${PROJECT_DIR}/inventory.env"
> "$INVENTORY"
echo "# Auto-generated $(date)" >> "$INVENTORY"
echo "# Source this file: source $INVENTORY" >> "$INVENTORY"

declare -A IPS
for vm in "${VMS[@]}"; do
    IP=$(multipass info "$vm" --format json | jq -r ".info.\"$vm\".ipv4[0]")
    IPS[$vm]=$IP
    VAR=$(echo "$vm" | tr '[:lower:]-' '[:upper:]_')_IP
    echo "export ${VAR}=${IP}" >> "$INVENTORY"
    info "  $vm → $IP"
done

# -----------------------------------------------------------------------------
# 5. Setup passwordless SSH from ceph-admin to all OSDs (cephadm needs this)
# -----------------------------------------------------------------------------
log "Configuring SSH trust from ceph-admin to OSD nodes..."
multipass exec ceph-admin -- sudo bash -c "
    [ -f /root/.ssh/id_rsa ] || ssh-keygen -t rsa -N '' -f /root/.ssh/id_rsa -q
"
ADMIN_KEY=$(multipass exec ceph-admin -- sudo cat /root/.ssh/id_rsa.pub)

for osd_node in ceph-osd1 ceph-osd2 ceph-osd3; do
    info "  Adding admin pubkey to $osd_node"
    multipass exec "$osd_node" -- sudo bash -c "
        mkdir -p /root/.ssh
        chmod 700 /root/.ssh
        grep -qxF '$ADMIN_KEY' /root/.ssh/authorized_keys 2>/dev/null || \
            echo '$ADMIN_KEY' >> /root/.ssh/authorized_keys
        chmod 600 /root/.ssh/authorized_keys
    "
done

# Also populate /etc/hosts on every VM
log "Populating /etc/hosts for name resolution..."
HOSTS_LINES=""
for vm in "${VMS[@]}"; do
    HOSTS_LINES+="${IPS[$vm]} ${vm}\n"
done
for vm in "${VMS[@]}"; do
    multipass exec "$vm" -- sudo bash -c "
        cp /etc/hosts /etc/hosts.bak 2>/dev/null || true
        # Remove old entries for our VMs
        sed -i '/# cloud-storage-cluster/,+10d' /etc/hosts
        echo '# cloud-storage-cluster' >> /etc/hosts
        printf '${HOSTS_LINES}' >> /etc/hosts
    "
done

# -----------------------------------------------------------------------------
log ""
log "============================================================"
log "  Infrastructure ready!"
log "============================================================"
cat "$INVENTORY" | grep -v '^#'
log ""
log "Next: ./02-setup-ceph-cluster.sh"
