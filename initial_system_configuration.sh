#!/bin/bash
# ==================================================================================================
# Copyright (c) 2026 Karl Vietmeier. All rights reserved.
# Licensed under the MIT License. See LICENSE file in the project root for details.
# This script is provided "as is", without warranty of any kind, express or implied.
# ==================================================================================================
# Description:
#   Bootstrap script for automated setup of a robust Linux performance testing environment.
#   Designed for both Debian/Ubuntu and RHEL/Rocky systems.
#
#   Features include:
#     - Logging & Lock Management: Cloud-init friendly lock-waiting and dual-output logging.
#     - Environment Stability: Disables OS auto-upgrades and firewalls for consistent benchmarking.
#     - Lab User Setup: Creates 'labuser' with sudo rights, standardized home dirs, and bash aliases.
#     - Dependency Management: Installs dev tools, libtool, RDMA headers, and system libraries.
#     - QEMU/Proxmox: Auto-detects KVM/QEMU guests; --proxmox forces qemu-guest-agent when needed.
#     - Network & Observability: Deploys core net-debug tools (mtr, tcpdump, etc.) and eBPF tracing utilities (bpftrace, bcc-tools, pwru).
#     - Time Synchronization: Configures Chrony using OCI/AWS metadata sources (idempotent rewrite).
#     - Source Builds (Idempotent): Clones and compiles Dool, Fio, iPerf3, Sockperf, and Elbencho.
#
# Usage:
#   sudo ./initial_system_configuration.sh [--proxmox]
#   PROXMOX=1 sudo -E ./initial_system_configuration.sh
#
# Notes:
#   Guests cannot reliably tell Proxmox from other KVM hosts (DMI/systemd-detect-virt only
#   report qemu/kvm). Use --proxmox (or PROXMOX=1) to force qemu-guest-agent install/enable
#   when auto-detect is wrong or missing.
# ==================================================================================================

### Safety valves
set -euo pipefail

PROXMOX_FLAG=false
if [[ "${PROXMOX:-0}" == "1" || "${PROXMOX:-}" == "true" ]]; then
    PROXMOX_FLAG=true
fi

while [[ $# -gt 0 ]]; do
    case "$1" in
        --proxmox)
            PROXMOX_FLAG=true
            shift
            ;;
        -h|--help)
            sed -n '7,32p' "$0"
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 [--proxmox]" >&2
            exit 1
            ;;
    esac
done

###====================================================================================###
### 1. Logging & System Lock Waiter
###====================================================================================###
exec > >(tee -a /tmp/compiletools-out.log) 2>&1
echo "compiletools_full.sh started at $(date) (proxmox_flag=${PROXMOX_FLAG})"

LOG_FILE="/tmp/cloud-init-out.txt"

wait_for_locks() {
    echo "Checking for system locks..."
    local max_retries=60 # Roughly 5 minutes total timeout
    local count=0

    while fuser /var/lib/dpkg/lock-frontend /var/lib/apt/lists/lock /var/cache/dnf/metadata_lock.pid >/dev/null 2>&1; do
        sleep 5
        count=$((count + 1))
        if [ "$count" -ge "$max_retries" ]; then
            echo "Timeout waiting for package manager locks. Proceeding anyway..."
            break
        fi
    done

    count=0
    while [ -f /etc/passwd.lock ] || [ -f /etc/group.lock ] || [ -f /etc/ptmp ] || [ -f /etc/gtmp ]; do
        sleep 2
        count=$((count + 1))
        if [ "$count" -ge "$max_retries" ]; then
            echo "Timeout waiting for user account locks. Proceeding anyway..."
            break
        fi
    done
}

# True under QEMU/KVM. Cannot distinguish Proxmox from other KVM hypervisors.
_is_qemu_kvm() {
    if command -v systemd-detect-virt >/dev/null 2>&1; then
        case "$(systemd-detect-virt 2>/dev/null || true)" in
            qemu|kvm) return 0 ;;
        esac
    fi
    local vendor product
    vendor="$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || true)"
    product="$(cat /sys/class/dmi/id/product_name 2>/dev/null || true)"
    case "${vendor}${product}" in
        *[Qq][Ee][Mm][Uu]*) return 0 ;;
    esac
    return 1
}

_ensure_qemu_guest_agent() {
    local reason="$1"
    echo ">>> [QEMU] Ensuring qemu-guest-agent (${reason})..."

    wait_for_locks
    if [ -f /etc/debian_version ]; then
        DEBIAN_FRONTEND=noninteractive apt-get install -y qemu-guest-agent
    elif [ -f /etc/redhat-release ]; then
        dnf install -y qemu-guest-agent
    else
        echo "!!! [QEMU] Unsupported distro for qemu-guest-agent install; skipping."
        return 0
    fi

    systemctl enable --now qemu-guest-agent 2>/dev/null \
        || systemctl enable --now qemu-guest-agent.service 2>/dev/null \
        || true

    if systemctl is-active --quiet qemu-guest-agent 2>/dev/null \
        || systemctl is-active --quiet qemu-guest-agent.service 2>/dev/null; then
        echo ">>> [QEMU] qemu-guest-agent is active."
    elif [[ -e /dev/virtio-ports/org.qemu.guest_agent.0 ]]; then
        echo ">>> [QEMU] Guest agent virtio port present; service may still be starting."
    else
        echo "!!! [QEMU] qemu-guest-agent installed but not active (enable agent in Proxmox VM Options)."
    fi

    # Prompt tag for bashrc / lab shells (DMI cannot say "Proxmox")
    echo "ProxVM" > /etc/lab-env-tag
    echo ">>> [QEMU] Wrote /etc/lab-env-tag (ENV_TAG=[ProxVM])."
}

###====================================================================================###
### 2. Disable OS Auto-Upgrades & Firewalls
###====================================================================================###
echo ">>> [SYSTEM] Disabling auto-upgrades and firewalls..."

if [ -f /etc/debian_version ]; then
    # Disable Ubuntu Unattended Upgrades
    echo 'APT::Periodic::Update-Package-Lists "0";' > /etc/apt/apt.conf.d/20auto-upgrades
    echo 'APT::Periodic::Unattended-Upgrade "0";' >> /etc/apt/apt.conf.d/20auto-upgrades
    systemctl stop unattended-upgrades apt-daily.timer apt-daily-upgrade.timer || true
    systemctl disable unattended-upgrades apt-daily.timer apt-daily-upgrade.timer || true
    systemctl mask unattended-upgrades apt-daily.service apt-daily-upgrade.service || true

    # Firewall
    ufw disable || true

elif [ -f /etc/redhat-release ]; then
    # Disable DNF Automatic upgrades
    systemctl stop dnf-automatic.timer || true
    systemctl disable dnf-automatic.timer || true

    # Firewall
    systemctl stop firewalld nftables || true
    systemctl disable firewalld nftables || true
fi

###====================================================================================###
### 3. User and Directory Setup
###====================================================================================###
wait_for_locks
if ! id -u labuser >/dev/null 2>&1; then
    if [ -f /etc/debian_version ]; then
        useradd -m -s /bin/bash -G sudo labuser
    elif [ -f /etc/redhat-release ]; then
        useradd -m -s /bin/bash -G wheel labuser
    fi
    echo "labuser ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/labuser
fi

LABUSER_HOME="/home/labuser"
mkdir -p "$LABUSER_HOME/output" "$LABUSER_HOME/git" "/root/git"
chown -R labuser:labuser "$LABUSER_HOME"

USERENV=$(cat <<'EOF'
### Aliases
alias la="ls -Av"
alias ls="ls -hF --color=auto"
alias l="ls -CFv"
alias ll='ls -lhvF --group-directories-first'
alias lla='ls -alhvF --group-directories-first'
alias grep='grep --color=auto'
alias cdb='cd -'
alias cdu='cd ..'
alias df='df -kh'
alias du='du -h'

### Settings
set -o vi
bind 'set bell-style none'
export PATH=$PATH:/usr/share/bcc/tools

### Prompt (ProxVM / cloud tag via /etc/lab-env-tag or ENV_TAG)
if [[ -z "${ENV_TAG:-}" && -r /etc/lab-env-tag ]]; then
    ENV_TAG=" [$(tr -d '[:space:]' </etc/lab-env-tag)] "
fi
export ENV_TAG
case "$TERM" in
    xterm-color|*-256color)
        PS1='\[\033[01;32m\]\u@\h${ENV_TAG}\[\033[00m\]:\[\033[01;34m\]\w\[\033[00m\]\$ '
        ;;
    *)
        PS1='\u@\h${ENV_TAG}:\w\$ '
        ;;
esac

EOF
)

if ! grep -q "### Aliases" "$LABUSER_HOME/.bashrc"; then
    echo "$USERENV" >> "$LABUSER_HOME/.bashrc"
    echo "$USERENV" >> /root/.bashrc
fi

###====================================================================================###
### 4. Package Installation
###====================================================================================###
wait_for_locks
if [ -f /etc/debian_version ]; then
    DEBIAN_FRONTEND=noninteractive apt-get update -y
    DEBIAN_FRONTEND=noninteractive apt-get install -y \
        build-essential libboost-all-dev libssl-dev libncurses-dev libnuma-dev \
        libaio-dev librdmacm-dev libibverbs-dev cmake autoconf libtool libcurl4-openssl-dev uuid-dev \
        zlib1g-dev git python3-dev libarchive-dev chrony \
        bpftrace bpfcc-tools linux-headers-$(uname -r) \
        mtr-tiny tcpdump tshark ethtool socat netcat-openbsd jq netperf
elif [ -f /etc/redhat-release ]; then
    dnf groupinstall -y "Development Tools"
    dnf install -y epel-release

    # Enable CRB/Powertools for required devel packages
    dnf config-manager --set-enabled crb || dnf config-manager --set-enabled powertools || true

    # rpm-build + libarchive required for elbencho `make rpm` on Rocky/RHEL
    dnf install -y numactl-devel libaio-devel boost-devel ncurses-devel \
        openssl-devel cmake rdma-core-devel libtool libcurl-devel libuuid-devel \
        zlib zlib-devel git python3-devel libarchive libarchive-devel rpm-build chrony \
        bpftrace bcc-tools kernel-devel kernel-headers \
        mtr tcpdump wireshark-cli ethtool socat nc jq netperf
fi

###====================================================================================###
### 4b. QEMU guest agent (Proxmox / KVM)
###====================================================================================###
if [[ "$PROXMOX_FLAG" == true ]]; then
    _ensure_qemu_guest_agent "--proxmox / PROXMOX=1"
elif _is_qemu_kvm; then
    _ensure_qemu_guest_agent "auto-detected QEMU/KVM"
else
    echo ">>> [QEMU] Not a QEMU/KVM guest and --proxmox not set; skipping qemu-guest-agent."
fi

###====================================================================================###
### 5. Chrony Configuration (OCI-Aware, idempotent)
###====================================================================================###
[ -f /etc/debian_version ] && CHRONY_CONF="/etc/chrony/chrony.conf" || CHRONY_CONF="/etc/chrony.conf"

if curl -s --connect-timeout 1 http://169.254.169.254/opc/v1/instance/ >/dev/null 2>&1; then
    CHRONY_SERVER_LINE="server 169.254.169.254 iburst"
elif curl -s --connect-timeout 1 http://169.254.169.254/latest/meta-data/ >/dev/null 2>&1; then
    CHRONY_SERVER_LINE="server 169.254.169.123 prefer iburst"
else
    CHRONY_SERVER_LINE="pool pool.ntp.org iburst"
fi

# Full rewrite so re-runs do not duplicate driftfile/makestep/rtcsync
cat > "$CHRONY_CONF" <<EOF
${CHRONY_SERVER_LINE}
driftfile /var/lib/chrony/drift
makestep 1.0 3
rtcsync
EOF
systemctl enable --now chronyd || systemctl enable --now chrony

###====================================================================================###
### 6. Performance Tools (Idempotent)
###====================================================================================###
_smart_build() {
    local url=$1 dir=$2 cmd=$3
    cd /root/git

    if [ -f "$dir/.build_success" ]; then
        echo ">>> [SKIP] $dir already successfully built."
    else
        echo ">>> [BUILD] $dir..."
        rm -rf "$dir" # Ensure clean state
        git clone "$url" "$dir"
        cd "$dir"

        if eval "$cmd"; then
            touch .build_success
            echo ">>> [SUCCESS] $dir installed."
        else
            echo "!!! [FAIL] $dir failed. Cleaning up."
            cd /root/git && rm -rf "$dir"
            return 1
        fi
    fi
}

_install_pwru() {
    if [ -f "/usr/local/bin/pwru" ]; then
        echo ">>> [SKIP] pwru already installed."
    else
        echo ">>> [INSTALL] pwru..."
        local arch=$(uname -m)
        local pwru_arch="amd64"
        [ "$arch" = "aarch64" ] && pwru_arch="arm64"

        # Use --arg to pass variables into jq safely without bash quote escaping hell
        local dl_url=$(curl -s https://api.github.com/repos/cilium/pwru/releases/latest | jq -r --arg a "linux-${pwru_arch}.tar.gz" '.assets[] | select(.name | endswith($a)) | .browser_download_url')

        if [ -n "$dl_url" ]; then
            curl -sL "$dl_url" -o /tmp/pwru.tar.gz
            tar -xzf /tmp/pwru.tar.gz -C /usr/local/bin/ pwru
            rm -f /tmp/pwru.tar.gz
            echo ">>> [SUCCESS] pwru installed."
        else
            echo "!!! [FAIL] Could not find pwru download URL."
        fi
    fi
}

_install_pwru
_smart_build "https://github.com/scottchiefbaker/dool.git" "dool" "./install.py"
_smart_build "https://github.com/axboe/fio.git" "fio" "./configure && make -j$(nproc) && make install"
_smart_build "https://github.com/esnet/iperf.git" "iperf" "./configure && make -j$(nproc) && make install && echo '/usr/local/lib' > /etc/ld.so.conf.d/iperf.conf && ldconfig"
_smart_build "https://github.com/mellanox/sockperf" "sockperf" "./autogen.sh && ./configure && make -j$(nproc) && make install"

# Elbencho (Rocky/RHEL: S3 via AWS CRT avoids broken FindOpenSSL "/include"; arch-aware RPM)
# OPENSSL_LIBRARIES=/usr/lib64 is invalid and made OpenSSL::Crypto use INTERFACE path "/include".
EL_RPM_ARCH="$(uname -m)"
if [ -f /etc/redhat-release ]; then
    EL_CMD="if [[ ! -f /usr/include/openssl/ssl.h ]]; then echo 'openssl-devel missing' >&2; exit 1; fi; \
            unset OPENSSL_LIBRARIES OPENSSL_ROOT_DIR OPENSSL_INCLUDE_DIR OPENSSL_CRYPTO_LIBRARY OPENSSL_SSL_LIBRARY; \
            make S3_SUPPORT=1 S3_AWSCRT=1 -j\$(nproc) && \
            make rpm && dnf install -y ./packaging/RPMS/${EL_RPM_ARCH}/elbencho*.rpm"
else
    EL_CMD="make S3_SUPPORT=1 S3_AWSCRT=1 -j\$(nproc) && make install"
fi
_smart_build "https://github.com/breuner/elbencho.git" "elbencho" "$EL_CMD"

echo "compiletools_full.sh completed at $(date)" >> "$LOG_FILE"
