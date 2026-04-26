#!/bin/bash
# =============================================================================
# 03-configure-erasure-coding.sh  (MicroCeph version)
# Creates RAID 6 equivalent using Ceph erasure coding (k=2, m=2)
# =============================================================================
set -e

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
log()  { echo -e "${GREEN}[+]${NC} $1"; }
info() { echo -e "${BLUE}[i]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
source "${PROJECT_DIR}/inventory.env"

ADMIN=ceph-admin
EC_PROFILE="raid6-profile"
EC_POOL="raid6-data"

# MicroCeph uses 'microceph.ceph' instead of 'ceph'
CEPH="sudo microceph.ceph"

log "=== Configuring Ceph Erasure Coding (RAID 6 equivalent) ==="

# -----------------------------------------------------------------------------
# 1. Create erasure code profile
# -----------------------------------------------------------------------------
log "Creating EC profile: $EC_PROFILE (k=2, m=2)..."
multipass exec $ADMIN -- bash -c "
    $CEPH osd erasure-code-profile rm $EC_PROFILE 2>/dev/null || true
    $CEPH osd erasure-code-profile set $EC_PROFILE \
        k=2 \
        m=2 \
        plugin=jerasure \
        technique=reed_sol_van \
        crush-failure-domain=host
    echo 'Profile created:'
    $CEPH osd erasure-code-profile get $EC_PROFILE
"

# -----------------------------------------------------------------------------
# 2. Create erasure-coded pool
# -----------------------------------------------------------------------------
log "Creating erasure-coded pool: $EC_POOL..."
multipass exec $ADMIN -- bash -c "
    if $CEPH osd pool ls | grep -q '^${EC_POOL}$'; then
        echo 'Pool already exists — skipping'
    else
        $CEPH osd pool create $EC_POOL 32 32 erasure $EC_PROFILE
        $CEPH osd pool application enable $EC_POOL rbd
        $CEPH osd pool set $EC_POOL allow_ec_overwrites true
    fi
"

# -----------------------------------------------------------------------------
# 3. Create a companion replicated metadata pool
# -----------------------------------------------------------------------------
log "Creating replicated metadata pool..."
multipass exec $ADMIN -- bash -c "
    if ! $CEPH osd pool ls | grep -q '^raid6-metadata$'; then
        $CEPH osd pool create raid6-metadata 16 16 replicated
        $CEPH osd pool application enable raid6-metadata rbd
    fi
"

# -----------------------------------------------------------------------------
# 4. Write test data to prove erasure coding works
# -----------------------------------------------------------------------------
log "Writing test data to prove erasure coding..."
multipass exec $ADMIN -- sudo bash -c "
    dd if=/dev/urandom of=/tmp/test-data.bin bs=1M count=5 status=none
    microceph.ceph osd pool stats $EC_POOL || true
    rados -p $EC_POOL --conf=/var/snap/microceph/current/conf/ceph.conf --keyring=/var/snap/microceph/current/conf/ceph.keyring put test-object /tmp/test-data.bin
    rados -p $EC_POOL --conf=/var/snap/microceph/current/conf/ceph.conf --keyring=/var/snap/microceph/current/conf/ceph.keyring ls
    echo '--- Object placement (shows chunks on different hosts) ---'
    microceph.ceph osd map $EC_POOL test-object
"

# -----------------------------------------------------------------------------
# 5. Show pool status
# -----------------------------------------------------------------------------
log ""
log "=============== ERASURE-CODED POOLS ==============="
multipass exec $ADMIN -- bash -c "
    $CEPH osd pool ls detail | grep -A2 'raid6' || true
    echo '---'
    $CEPH df
    echo '---'
    echo 'Cluster health:'
    $CEPH health detail
"
log "=================================================="
log ""
log "✓ RAID 6 equivalent storage is configured."
log "✓ Pool '$EC_POOL' will survive 2 simultaneous OSD/host failures."
log ""
log "Next: ./04-deploy-monitoring.sh"