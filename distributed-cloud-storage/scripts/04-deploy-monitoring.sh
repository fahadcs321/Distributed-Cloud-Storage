#!/bin/bash
# =============================================================================
# 04-deploy-monitoring.sh
# Deploys Sensu + Prometheus + Grafana + Alertmanager on the monitoring VM.
# Also installs node_exporter on ceph-admin and installs Sensu agents everywhere.
# =============================================================================
set -e

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; RED='\033[0;31m'; NC='\033[0m'
log()  { echo -e "${GREEN}[+]${NC} $1"; }
info() { echo -e "${BLUE}[i]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
source "${PROJECT_DIR}/inventory.env"

log "=== Deploying monitoring stack ==="


# -----------------------------------------------------------------------------
# 2. Copy monitoring stack files to the monitoring VM
# -----------------------------------------------------------------------------
log "Preparing Prometheus config with live IPs..."
PROM_CONFIG="/tmp/prometheus.yml"
sed -e "s|__CEPH_ADMIN_IP__|${CEPH_ADMIN_IP}|g" \
    -e "s|__CEPH_OSD1_IP__|${CEPH_OSD1_IP}|g" \
    -e "s|__CEPH_OSD2_IP__|${CEPH_OSD2_IP}|g" \
    -e "s|__CEPH_OSD3_IP__|${CEPH_OSD3_IP}|g" \
    "${PROJECT_DIR}/configs/prometheus/prometheus.yml" > "$PROM_CONFIG"

log "Copying monitoring configs to monitoring VM..."
multipass exec monitoring -- sudo mkdir -p /opt/monitoring/{prometheus,grafana/provisioning/datasources,grafana/provisioning/dashboards,grafana/dashboards,alertmanager,sensu}

# Use multipass transfer to copy files
multipass transfer "$PROM_CONFIG"                                           monitoring:/tmp/prometheus.yml
multipass transfer "${PROJECT_DIR}/configs/prometheus/alerts.yml"           monitoring:/tmp/alerts.yml
multipass transfer "${PROJECT_DIR}/configs/prometheus/alertmanager.yml"     monitoring:/tmp/alertmanager.yml
multipass transfer "${PROJECT_DIR}/docker-compose/monitoring-stack.yml"     monitoring:/tmp/docker-compose.yml
multipass transfer "${PROJECT_DIR}/configs/grafana/provisioning/datasources/prometheus.yml" monitoring:/tmp/grafana-datasource.yml
multipass transfer "${PROJECT_DIR}/configs/grafana/provisioning/dashboards/dashboards.yml"  monitoring:/tmp/grafana-dashboards-provision.yml

for dash in cluster-overview performance reliability resources; do
    multipass transfer "${PROJECT_DIR}/configs/grafana/dashboards/${dash}.json" "monitoring:/tmp/${dash}.json"
done

# Move files to final locations on the VM
multipass exec monitoring -- sudo bash -c '
    mv /tmp/prometheus.yml                   /opt/monitoring/prometheus/prometheus.yml
    mv /tmp/alerts.yml                        /opt/monitoring/prometheus/alerts.yml
    mv /tmp/alertmanager.yml                  /opt/monitoring/alertmanager/alertmanager.yml
    mv /tmp/docker-compose.yml                /opt/monitoring/docker-compose.yml
    mv /tmp/grafana-datasource.yml            /opt/monitoring/grafana/provisioning/datasources/prometheus.yml
    mv /tmp/grafana-dashboards-provision.yml  /opt/monitoring/grafana/provisioning/dashboards/dashboards.yml
    mv /tmp/*.json                            /opt/monitoring/grafana/dashboards/
    chown -R root:root /opt/monitoring
'

# -----------------------------------------------------------------------------
# 3. Launch the Docker Compose stack
# -----------------------------------------------------------------------------
log "Starting monitoring stack (Prometheus + Grafana + Sensu + Alertmanager)..."
multipass exec monitoring -- sudo bash -c "
    cd /opt/monitoring
    docker compose -f docker-compose.yml up -d 2>/dev/null || docker-compose -f docker-compose.yml up -d
"

info "Waiting 30s for containers to initialize..."
sleep 30

log "Container status:"
multipass exec monitoring -- sudo docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'

# -----------------------------------------------------------------------------
# 4. Install Sensu agent on all nodes
# -----------------------------------------------------------------------------
log "Installing Sensu agents on all cluster nodes..."
for node in ceph-admin ceph-osd1 ceph-osd2 ceph-osd3; do
    info "  Installing on $node..."
    multipass exec $node -- sudo bash -c "
        if ! command -v sensu-agent &>/dev/null; then
            curl -s https://packagecloud.io/install/repositories/sensu/stable/script.deb.sh | bash
            apt-get install -y sensu-go-agent
        fi

        mkdir -p /etc/sensu
        cat > /etc/sensu/agent.yml <<EOF
---
backend-url:
  - ws://${MONITORING_IP}:8081
name: ${node}
namespace: default
subscriptions:
  - linux
  - storage
  - ceph-cluster
password: P@ssw0rd!
deregister: true
cache-dir: /var/cache/sensu/sensu-agent
log-level: warn
labels:
  role: storage
  cluster: cloud-storage-assignment
EOF
        systemctl enable --now sensu-agent
        systemctl restart sensu-agent
    "
done

# -----------------------------------------------------------------------------
# 5. Print access info
# -----------------------------------------------------------------------------
log ""
log "================ MONITORING DEPLOYED ================"
log "  Grafana:      http://${MONITORING_IP}:3000  (admin / CloudAdmin2026)"
log "  Prometheus:   http://${MONITORING_IP}:9090"
log "  Sensu Web:    http://${MONITORING_IP}:3001  (admin / P@ssw0rd!)"
log "  Alertmanager: http://${MONITORING_IP}:9093"
log "====================================================="
log ""
log "Next: ./05-configure-sensu-checks.sh"
