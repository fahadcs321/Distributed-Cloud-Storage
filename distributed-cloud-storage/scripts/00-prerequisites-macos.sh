#!/bin/bash
# =============================================================================
# 00-prerequisites-macos.sh
# Installs Multipass, Docker Desktop, and helper tools on MacBook (Apple Silicon)
# =============================================================================
set -e

# Colors
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
log()  { echo -e "${GREEN}[+]${NC} $1"; }
warn() { echo -e "${YELLOW}[!]${NC} $1"; }
err()  { echo -e "${RED}[✗]${NC} $1"; }

log "=== Cloud Storage Assignment — Prerequisites Installer (macOS) ==="

# -----------------------------------------------------------------------------
# 1. Confirm we are on macOS / Apple Silicon
# -----------------------------------------------------------------------------
if [[ "$(uname)" != "Darwin" ]]; then
    err "This script is for macOS only."
    exit 1
fi

ARCH=$(uname -m)
log "Detected architecture: ${ARCH}"
if [[ "$ARCH" != "arm64" ]]; then
    warn "You are not on Apple Silicon. Script will still work but is tuned for M-series."
fi

# -----------------------------------------------------------------------------
# 2. Homebrew
# -----------------------------------------------------------------------------
if ! command -v brew &>/dev/null; then
    log "Installing Homebrew..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> ~/.zprofile
    eval "$(/opt/homebrew/bin/brew shellenv)"
else
    log "Homebrew already installed ($(brew --version | head -1))"
fi

# -----------------------------------------------------------------------------
# 3. Multipass (for Ubuntu VMs) — runs natively on Apple Silicon via QEMU/hypervisor
# -----------------------------------------------------------------------------
if ! command -v multipass &>/dev/null; then
    log "Installing Multipass..."
    brew install --cask multipass
else
    log "Multipass already installed ($(multipass version | head -1))"
fi

# -----------------------------------------------------------------------------
# 4. Docker Desktop (needed on the monitoring VM for Sensu/Prom/Grafana stack)
#    We also install docker CLI on host for convenience.
# -----------------------------------------------------------------------------


# -----------------------------------------------------------------------------
# 5. Helper CLIs
# -----------------------------------------------------------------------------
for pkg in jq yq wget curl sshpass; do
    if ! command -v $pkg &>/dev/null; then
        log "Installing $pkg..."
        brew install $pkg || warn "Failed to install $pkg — continuing"
    fi
done

# -----------------------------------------------------------------------------
# 6. Resource check
# -----------------------------------------------------------------------------
TOTAL_RAM_GB=$(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 ))
log "System RAM: ${TOTAL_RAM_GB} GB"
if (( TOTAL_RAM_GB < 16 )); then
    warn "You have <16 GB RAM. Consider reducing VM sizes in 01-create-infrastructure.sh."
fi

DISK_FREE_GB=$(df -g / | awk 'NR==2 {print $4}')
log "Free disk: ${DISK_FREE_GB} GB"
if (( DISK_FREE_GB < 60 )); then
    warn "You have <60 GB free. Assignment needs ~50 GB for VMs + Ceph OSDs."
fi

# -----------------------------------------------------------------------------
# 7. Set Multipass driver for Apple Silicon
# -----------------------------------------------------------------------------
log "Configuring Multipass driver (qemu) for Apple Silicon..."
multipass set local.driver=qemu 2>/dev/null || true

# -----------------------------------------------------------------------------
log "=== Prerequisites installed successfully ==="
log "Next step: ./01-create-infrastructure.sh"
