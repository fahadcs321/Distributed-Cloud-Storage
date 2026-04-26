#!/bin/bash
# =============================================================================
# 02-setup-ceph-cluster.sh
# Bootstraps a Ceph cluster on ceph-admin and adds OSD nodes.
# Uses cephadm (the modern containerized Ceph deployment tool).
# =============================================================================
set -e

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; RED='\033[0;31m'; NC='\033[0m'
log()  { echo -e "${GREEN}[+]${NC} $1"; }
info() { echo -e "${BLUE}[i]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
err()  { echo -e "${RED}[✗]${NC} $1"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
source "${PROJECT_DIR}/inventory.env"

ADMIN=ceph-admin
OSD_NODES=(ceph-osd1 ceph-osd2 ceph-osd3)

log "=== Bootstrapping Ceph cluster on $ADMIN (IP=$CEPH_ADMIN_IP) ==="

# -----------------------------------------------------------------------------
# 1. Bootstrap the cluster on ceph-admin
# -----------------------------------------------------------------------------
log "Running cephadm bootstrap..."
multipass exec $ADMIN -- sudo bash -c "
    if [ ! -f /etc/ceph/ceph.conf ]; then
        cephadm bootstrap \
            --mon-ip $CEPH_ADMIN_IP \
            --initial-dashboard-user admin \
            --initial-dashboard-password CloudAdmin2026 \
            --dashboard-password-noupdate \
            --allow-fqdn-hostname \
            --skip-mon-network 2>&1 | tail -30
    else
        echo 'Ceph already bootstrapped'
    fi

    # Install ceph CLI on host
    cephadm install ceph-common 2>/dev/null || true
"

# -----------------------------------------------------------------------------
# 2. Copy cluster SSH key & ceph.conf from admin to OSD nodes
# -----------------------------------------------------------------------------
log "Distributing cluster SSH public key to OSD nodes..."
CEPH_PUB_KEY=$(multipass exec $ADMIN -- sudo cat /etc/ceph/ceph.pub)

for node in "${OSD_NODES[@]}"; do
    info "  Installing ceph pub-key on $node"
    multipass exec "$node" -- sudo bash -c "
        mkdir -p /root/.ssh
        grep -qxF '$CEPH_PUB_KEY' /root/.ssh/authorized_keys 2>/dev/null || \
            echo '$CEPH_PUB_KEY' >> /root/.ssh/authorized_keys
        chmod 600 /root/.ssh/authorized_keys
    "
done

# -----------------------------------------------------------------------------
# 3. Add OSD nodes to the cluster
# -----------------------------------------------------------------------------
log "Adding OSD hosts to the Ceph cluster..."
for node in "${OSD_NODES[@]}"; do
    IP_VAR=$(echo "$node" | tr '[:lower:]-' '[:upper:]_')_IP
    NODE_IP=${!IP_VAR}
    info "  Adding $node ($NODE_IP)..."
    multipass exec $ADMIN -- sudo ceph orch host add "$node" "$NODE_IP" --labels osd || \
        warn "  $node may already be added"
done

info "Waiting 10 seconds for cephadm to propagate..."
sleep 10

# -----------------------------------------------------------------------------
# 4. Discover and add OSDs from loop-back devices
# -----------------------------------------------------------------------------
log "Discovering available block devices..."
multipass exec $ADMIN -- sudo ceph orch device ls --refresh || true
sleep 15
multipass exec $ADMIN -- sudo ceph orch device ls

log "Adding all available devices as OSDs..."
multipass exec $ADMIN -- sudo ceph orch apply osd --all-available-devices --unmanaged=false

info "Waiting for OSDs to come up (this can take 2-3 minutes)..."
for i in $(seq 1 36); do
    OSD_UP=$(multipass exec $ADMIN -- sudo ceph osd stat --format json 2>/dev/null | jq '.num_up_osds // 0')
    OSD_IN=$(multipass exec $ADMIN -- sudo ceph osd stat --format json 2>/dev/null | jq '.num_in_osds // 0')
    info "  [${i}/36] OSDs up=$OSD_UP in=$OSD_IN"
    if [ "$OSD_UP" -ge 6 ]; then
        log "  Enough OSDs are up to proceed!"
        break
    fi
    sleep 10
done

# -----------------------------------------------------------------------------
# 5. Enable Ceph Prometheus exporter (gives us cluster metrics)
# -----------------------------------------------------------------------------
log "Enabling Ceph Prometheus module..."
multipass exec $ADMIN -- sudo ceph mgr module enable prometheus || true
multipass exec $ADMIN -- sudo ceph config set mgr mgr/prometheus/server_addr 0.0.0.0
multipass exec $ADMIN -- sudo ceph config set mgr mgr/prometheus/server_port 9283

# -----------------------------------------------------------------------------
# 6. Show cluster status
# -----------------------------------------------------------------------------
log ""
log "=============== CLUSTER STATUS ==============="
multipass exec $ADMIN -- sudo ceph -s
log ""
multipass exec $ADMIN -- sudo ceph osd tree
log "=============================================="
log ""
log "  Ceph cluster is UP!"
log "  Dashboard: https://${CEPH_ADMIN_IP}:8443"
log "  Login:     admin / CloudAdmin2026"
log ""
log "Next: ./03-configure-erasure-coding.sh"
