#!/bin/bash
# =============================================================================
# run-all.sh — executes steps 00 through 05 end-to-end.
# Step 06 (fault tolerance demo) is interactive and NOT included here.
# =============================================================================
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
banner() { echo -e "\n${GREEN}================================================================${NC}"
           echo -e "${GREEN}  $1${NC}"
           echo -e "${GREEN}================================================================${NC}\n"; }

chmod +x *.sh

banner "STEP 00/05 — Prerequisites (macOS)"
./00-prerequisites-macos.sh

banner "STEP 01/05 — Creating 5 Ubuntu VMs via Multipass"
./01-create-infrastructure.sh

banner "STEP 02/05 — Bootstrapping Ceph cluster"
./02-setup-ceph-cluster.sh

banner "STEP 03/05 — Configuring erasure coding (RAID 6 equivalent)"
./03-configure-erasure-coding.sh

banner "STEP 04/05 — Deploying monitoring stack"
./04-deploy-monitoring.sh

banner "STEP 05/05 — Registering Sensu checks"
./05-configure-sensu-checks.sh

source "$(dirname "$SCRIPT_DIR")/inventory.env"

cat <<EOF

${GREEN}
╔═══════════════════════════════════════════════════════════════╗
║  ASSIGNMENT INFRASTRUCTURE IS LIVE                            ║
╠═══════════════════════════════════════════════════════════════╣
║  Grafana    → http://${MONITORING_IP}:3000   (admin / CloudAdmin2026)   ║
║  Prometheus → http://${MONITORING_IP}:9090                              ║
║  Sensu Web  → http://${MONITORING_IP}:3001   (admin / P@ssw0rd!)        ║
║  Ceph Dash  → https://${CEPH_ADMIN_IP}:8443  (admin / CloudAdmin2026)   ║
╚═══════════════════════════════════════════════════════════════╝
${NC}

Open Grafana now and wait ~2 minutes for data to populate.

To run the fault-tolerance demo (interactive):
    ./06-test-fault-tolerance.sh

To tear everything down:
    ./cleanup.sh
EOF
