#!/bin/bash
# =============================================================================
# 05-configure-sensu-checks.sh
# Registers all 7 Sensu checks, the email handler, and the ceph-cluster
# subscription on ceph-admin. Runs sensuctl INSIDE the sensu-backend container.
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

SENSU_BACKEND_CTR=sensu-backend
SENSU_ADMIN_USER=admin
SENSU_ADMIN_PASS='P@ssw0rd!'

log "=== Registering Sensu checks, handlers, and entities ==="

# -----------------------------------------------------------------------------
# 1. Wait for Sensu backend to be healthy
# -----------------------------------------------------------------------------
info "Waiting for Sensu backend to be ready..."
for i in $(seq 1 30); do
    if multipass exec monitoring -- sudo docker exec $SENSU_BACKEND_CTR sensuctl version 2>/dev/null | grep -q "sensu-backend"; then
        log "  Sensu backend is up"
        break
    fi
    [ "$i" -eq 30 ] && { err "Sensu backend did not become ready"; exit 1; }
    sleep 3
done

# -----------------------------------------------------------------------------
# 2. Configure sensuctl on the backend container
# -----------------------------------------------------------------------------
log "Configuring sensuctl inside backend container..."
multipass exec monitoring -- sudo docker exec $SENSU_BACKEND_CTR \
    sensuctl configure --non-interactive \
        --username "$SENSU_ADMIN_USER" \
        --password "$SENSU_ADMIN_PASS" \
        --url http://localhost:8080 \
        --format tabular

# -----------------------------------------------------------------------------
# 3. Copy check YAML files into the backend container
# -----------------------------------------------------------------------------
log "Transferring check definitions to monitoring VM..."
multipass exec monitoring -- sudo mkdir -p /opt/monitoring/sensu/checks /opt/monitoring/sensu/handlers /opt/monitoring/sensu/entities

for f in "${PROJECT_DIR}"/configs/sensu/checks/*.yaml; do
    name=$(basename "$f")
    multipass transfer "$f" "monitoring:/tmp/${name}"
    multipass exec monitoring -- sudo mv "/tmp/${name}" "/opt/monitoring/sensu/checks/${name}"
done

multipass transfer "${PROJECT_DIR}/configs/sensu/handlers/email.yaml"              monitoring:/tmp/email.yaml
multipass exec monitoring -- sudo mv /tmp/email.yaml /opt/monitoring/sensu/handlers/email.yaml

multipass transfer "${PROJECT_DIR}/configs/sensu/entities/ceph-admin-entity.yaml"  monitoring:/tmp/ceph-admin-entity.yaml
multipass exec monitoring -- sudo mv /tmp/ceph-admin-entity.yaml /opt/monitoring/sensu/entities/ceph-admin-entity.yaml

# Copy from VM host into container
multipass exec monitoring -- sudo docker cp /opt/monitoring/sensu/checks   $SENSU_BACKEND_CTR:/tmp/checks
multipass exec monitoring -- sudo docker cp /opt/monitoring/sensu/handlers $SENSU_BACKEND_CTR:/tmp/handlers
multipass exec monitoring -- sudo docker cp /opt/monitoring/sensu/entities $SENSU_BACKEND_CTR:/tmp/entities

# -----------------------------------------------------------------------------
# 4. Apply email handler & asset FIRST (checks reference it)
# -----------------------------------------------------------------------------
log "Registering email handler + asset..."
multipass exec monitoring -- sudo docker exec $SENSU_BACKEND_CTR \
    sensuctl create --file /tmp/handlers/email.yaml || \
    warn "  Email handler registration had issues — continuing (demo works without real SMTP)"

# -----------------------------------------------------------------------------
# 5. Apply all 7 checks
# -----------------------------------------------------------------------------
log "Registering 7 event-driven checks..."
for check in 01-node-heartbeat 02-disk-usage 03-raid-degraded \
             04-cpu-usage 05-memory-usage 06-network-latency 07-parity-rebuild; do
    info "  → ${check}"
    multipass exec monitoring -- sudo docker exec $SENSU_BACKEND_CTR \
        sensuctl create --file "/tmp/checks/${check}.yaml"
done

# -----------------------------------------------------------------------------
# 6. Patch ceph-admin entity to include ceph-cluster subscription
#    (so checks 03 and 07 are scheduled on it)
# -----------------------------------------------------------------------------
log "Adding 'ceph-cluster' subscription to ceph-admin entity..."
# Wait for entity registration
for i in $(seq 1 20); do
    if multipass exec monitoring -- sudo docker exec $SENSU_BACKEND_CTR \
       sensuctl entity info ceph-admin 2>/dev/null | grep -q "ceph-admin"; then
        break
    fi
    sleep 3
done

multipass exec monitoring -- sudo docker exec $SENSU_BACKEND_CTR bash -c "
    sensuctl entity update ceph-admin --subscriptions linux,storage,ceph-cluster 2>/dev/null || \
    sensuctl create --file /tmp/entities/ceph-admin-entity.yaml
"

# -----------------------------------------------------------------------------
# 7. Grant ceph-admin sudo access to ceph CLI (needed by checks 3 & 7)
# -----------------------------------------------------------------------------
log "Granting sensu user passwordless sudo for ceph CLI on ceph-admin..."
multipass exec ceph-admin -- sudo bash -c "
    echo 'sensu ALL=(ALL) NOPASSWD: /usr/bin/ceph, /usr/sbin/ceph' > /etc/sudoers.d/sensu-ceph
    chmod 440 /etc/sudoers.d/sensu-ceph
"

# -----------------------------------------------------------------------------
# 8. List everything that got registered
# -----------------------------------------------------------------------------
log ""
log "========== REGISTERED SENSU RESOURCES =========="
info "Checks:"
multipass exec monitoring -- sudo docker exec $SENSU_BACKEND_CTR sensuctl check list --format tabular
info ""
info "Entities (agents):"
multipass exec monitoring -- sudo docker exec $SENSU_BACKEND_CTR sensuctl entity list --format tabular
info ""
info "Handlers:"
multipass exec monitoring -- sudo docker exec $SENSU_BACKEND_CTR sensuctl handler list --format tabular
log "================================================"
log ""
log "✓ All 7 checks are now firing at their defined intervals"
log "✓ Open Sensu Web:  http://${MONITORING_IP}:3001   (admin / P@ssw0rd!)"
log ""
log "Next: ./06-test-fault-tolerance.sh"
