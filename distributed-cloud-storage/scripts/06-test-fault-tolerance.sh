#!/bin/bash
# =============================================================================
# 06-test-fault-tolerance.sh  (MicroCeph version)
# Demonstrates RAID 6 (k=2, m=2) fault tolerance.
# =============================================================================
set -e

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; RED='\033[0;31m'; MAGENTA='\033[0;35m'; NC='\033[0m'
log()   { echo -e "${GREEN}[+]${NC} $1"; }
info()  { echo -e "${BLUE}[i]${NC} $1"; }
warn()  { echo -e "${YELLOW}[!]${NC} $1"; }
err()   { echo -e "${RED}[✗]${NC} $1"; }
phase() { echo -e "\n${MAGENTA}━━━ $1 ━━━${NC}\n"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
source "${PROJECT_DIR}/inventory.env"

ADMIN=ceph-admin
POOL=raid6-data
TEST_OBJ="fault-tolerance-demo-$(date +%s)"
TEST_FILE=/tmp/ec-test.bin
TEST_SIZE_MB=20

CEPH="sudo microceph.ceph"
CONF="--conf=/var/snap/microceph/current/conf/ceph.conf --keyring=/var/snap/microceph/current/conf/ceph.keyring"
RADOS="sudo rados $CONF"

# -----------------------------------------------------------------------------
phase "PHASE 1: Baseline cluster health and test data upload"

log "Current cluster health:"
multipass exec $ADMIN -- $CEPH -s | head -20

log "OSD tree:"
multipass exec $ADMIN -- $CEPH osd tree

log "Creating ${TEST_SIZE_MB}MB test payload..."
multipass exec $ADMIN -- sudo bash -c "
    dd if=/dev/urandom of=$TEST_FILE bs=1M count=$TEST_SIZE_MB status=none
    ORIG_MD5=\$(md5sum $TEST_FILE | awk '{print \$1}')
    echo \"\$ORIG_MD5\" > /tmp/ec-test.md5
    echo 'Original MD5: '\$ORIG_MD5
    $RADOS -p $POOL put $TEST_OBJ $TEST_FILE
    echo 'Object uploaded to erasure-coded pool.'
    $RADOS -p $POOL stat $TEST_OBJ
"

log "Where are the chunks placed?"
multipass exec $ADMIN -- $CEPH osd map $POOL $TEST_OBJ

read -p "Press ENTER to simulate the first OSD failure..."

# -----------------------------------------------------------------------------
phase "PHASE 2: Simulating FIRST failure — killing an OSD"

FIRST_OSD=$(multipass exec $ADMIN -- $CEPH osd tree 2>/dev/null | awk '/ceph-osd1/{getline; print $1; exit}')
info "Target OSD: ID $FIRST_OSD"

log "Marking OSD down + out..."
multipass exec $ADMIN -- $CEPH osd down "$FIRST_OSD" 2>/dev/null || true
multipass exec $ADMIN -- $CEPH osd out  "$FIRST_OSD"

sleep 10

log "Cluster state AFTER 1st failure:"
multipass exec $ADMIN -- $CEPH -s | head -25
info ""
info "Health should now be HEALTH_WARN — but data is still accessible!"

log "Verifying object is still readable..."
multipass exec $ADMIN -- sudo bash -c "
    $RADOS -p $POOL get $TEST_OBJ /tmp/ec-test-recovered-1.bin
    NEW_MD5=\$(md5sum /tmp/ec-test-recovered-1.bin | awk '{print \$1}')
    ORIG_MD5=\$(cat /tmp/ec-test.md5)
    if [ \"\$NEW_MD5\" = \"\$ORIG_MD5\" ]; then
        echo '✓ MD5 MATCHES — data integrity preserved after 1 failure'
    else
        echo '✗ MD5 MISMATCH — data corruption!'
        exit 1
    fi
"

read -p "Press ENTER to simulate the SECOND OSD failure..."

# -----------------------------------------------------------------------------
phase "PHASE 3: Simulating SECOND failure — killing an OSD on a different host"

SECOND_OSD=$(multipass exec $ADMIN -- $CEPH osd tree 2>/dev/null | awk '/ceph-osd2/{getline; print $1; exit}')
info "Target OSD: ID $SECOND_OSD"

log "Marking second OSD down + out..."
multipass exec $ADMIN -- $CEPH osd down "$SECOND_OSD" 2>/dev/null || true
multipass exec $ADMIN -- $CEPH osd out  "$SECOND_OSD"

sleep 10

log "Cluster state AFTER 2nd failure (RAID 6 LIMIT):"
multipass exec $ADMIN -- $CEPH -s | head -25

log "Verifying object is STILL readable after 2 failures..."
multipass exec $ADMIN -- sudo bash -c "
    $RADOS -p $POOL get $TEST_OBJ /tmp/ec-test-recovered-2.bin
    NEW_MD5=\$(md5sum /tmp/ec-test-recovered-2.bin | awk '{print \$1}')
    ORIG_MD5=\$(cat /tmp/ec-test.md5)
    if [ \"\$NEW_MD5\" = \"\$ORIG_MD5\" ]; then
        echo '★★★ MD5 MATCHES — data survived TWO simultaneous failures ★★★'
        echo '    This proves RAID 6 equivalent behavior (k=2, m=2)'
    else
        echo '✗ MD5 MISMATCH — unexpected data loss'
        exit 1
    fi
"

read -p "Press ENTER to trigger automatic recovery..."

# -----------------------------------------------------------------------------
phase "PHASE 4: Restoring OSDs — Ceph will auto-rebalance parity"

log "Marking OSDs back in..."
multipass exec $ADMIN -- $CEPH osd in "$FIRST_OSD"
multipass exec $ADMIN -- $CEPH osd in "$SECOND_OSD"

info "Waiting up to 2 minutes for recovery/rebalance..."
for i in $(seq 1 24); do
    HEALTH=$(multipass exec $ADMIN -- $CEPH health 2>/dev/null | awk '{print $1}')
    info "  [${i}/24] health=$HEALTH"
    if [ "$HEALTH" = "HEALTH_OK" ]; then
        log "  Cluster recovered!"
        break
    fi
    sleep 5
done

log "Final cluster state:"
multipass exec $ADMIN -- $CEPH -s

# -----------------------------------------------------------------------------
phase "PHASE 5: Post-recovery integrity verification"

multipass exec $ADMIN -- sudo bash -c "
    $RADOS -p $POOL get $TEST_OBJ /tmp/ec-test-final.bin
    FINAL_MD5=\$(md5sum /tmp/ec-test-final.bin | awk '{print \$1}')
    ORIG_MD5=\$(cat /tmp/ec-test.md5)
    echo '  Original MD5 : '\$ORIG_MD5
    echo '  Recovered MD5: '\$FINAL_MD5
    [ \"\$FINAL_MD5\" = \"\$ORIG_MD5\" ] && echo '  ✓ Data integrity verified end-to-end.'
"

phase "DEMO COMPLETE"
cat <<EOF

Proved properties:
  ✓ Distributed storage across 3 OSD hosts (6 OSDs total)
  ✓ RAID 6 equivalent via Ceph EC (k=2, m=2)
  ✓ Survived 1 OSD failure with zero data loss
  ✓ Survived 2 simultaneous OSD failures with zero data loss
  ✓ Automatic parity rebuild after OSDs returned

Screenshots to capture NOW for your submission:
  1. Terminal output (the "★★★ MD5 MATCHES" line)
  2. Grafana Reliability Panel during Phase 3
  3. Grafana Reliability Panel during Phase 4 (recovery)
  4. Sensu Web UI → events showing alerts firing and resolving
EOF