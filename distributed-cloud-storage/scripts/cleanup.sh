#!/bin/bash
# =============================================================================
# cleanup.sh — destroys all 5 VMs and removes project state
# =============================================================================
set -e

YELLOW='\033[1;33m'; GREEN='\033[0;32m'; NC='\033[0m'

echo -e "${YELLOW}WARNING: This will DELETE all 5 VMs and their data.${NC}"
read -p "Type 'DELETE' to confirm: " CONFIRM
[ "$CONFIRM" = "DELETE" ] || { echo "Aborted."; exit 0; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

for vm in ceph-admin ceph-osd1 ceph-osd2 ceph-osd3 monitoring; do
    if multipass list --format json | jq -r '.list[].name' | grep -qx "$vm"; then
        echo -e "${GREEN}[+]${NC} Deleting $vm..."
        multipass delete --purge "$vm"
    fi
done

rm -f "${PROJECT_DIR}/inventory.env"

echo -e "${GREEN}[+]${NC} All VMs destroyed. Run ./run-all.sh to rebuild."
