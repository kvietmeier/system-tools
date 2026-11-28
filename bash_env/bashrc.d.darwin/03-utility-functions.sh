###===============================================================================================###
###  Misc utilities
###  File: .bashrc.d/03-functions-utility.sh
### 
###  Modified for Apple Silicon Mac OS
###
###  Purpose: 
###  Everything else that doesn't fit in the other categories, like 
###  custom functions and aliases
###
###  Created by Karl Vietmeier
###  License: Apache 2.0
###===============================================================================================###


#===============================================================================#
# Function: print_tfvars
# Purpose: Print common Terraform / provider-related env vars (if set)
#===============================================================================#
print_tfvars() {
    echo "Printing Terraform-related env values (empty if unset):"
    echo "-----------------------------------"
    echo "TF_VAR_vast_host: ${TF_VAR_vast_host:-}"
    echo "TF_VAR_vast_port: ${TF_VAR_vast_port:-}"
    echo "TF_VAR_vast_username: ${TF_VAR_vast_username:-}"
    echo "TF_VAR_vast_skip_ssl_verify: ${TF_VAR_vast_skip_ssl_verify:-}"
    echo "-----------------------------------"
    echo "(Passwords/tokens omitted — check ~/.bash_environment.sh locally)"
}   


#==============================================#
# Function: GetMyIP
# Purpose: Get public IP from ipinfo.io and export it
#==============================================#
get_my_ip() {
    # Attempt to get public IP from ipinfo.io
    if command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
        response=$(curl -s https://ipinfo.io)
        my_ip=$(echo "$response" | jq -r '.ip // empty')

        if [ -n "$my_ip" ]; then
            echo
            echo "Current Router/VPN IP: $my_ip"
            echo
            export MYIP="$my_ip"
        else
            echo "Unable to retrieve IP from ipinfo.io"
            return 1
        fi
    else
        echo "Error: curl and jq are required to run GetMyIP"
        return 2
    fi
}


# logson / logsoff
# ----------------
# Uses asciinema which must be installed separately, to record terminal sessions in a shareable format.
# https://docs.asciinema.org/
# logson starts an asciinema session, recording all commands and output in real time.
# Logs are saved in SESSION_LOGS_DIR with a unique filename: hostname_user_timestamp.cast.
# logsoff reminds you to stop logging by pressing Ctrl-D or typing exit.
logson() {
    # Check if asciinema is installed
    if ! command -v asciinema &> /dev/null; then
        echo "asciinema not found. Please install it first."
        return 1
    fi

    # Quoted the variable to prevent errors if the path contains spaces
    mkdir -p "$CONSOLE_LOGS_DIR"  
    TIMESTAMP=$(date +%Y-%m-%d_%H-%M-%S)
    
    # Use hostname -s to prevent macOS from appending local DNS suffixes to your files
    LOGFILE="${CONSOLE_LOGS_DIR}/$(hostname -s)_${USER}_${TIMESTAMP}.cast"

    echo "📄 Logging session to: $LOGFILE"
    echo "💡 Press Ctrl-D or type 'exit' to stop logging"

    asciinema rec "$LOGFILE"
}

logsoff() {
    echo "🟢 Press Ctrl-D in the asciinema session to stop logging."
}

# List all asciinema logs in CONSOLE_LOGS_DIR
listlogs() {
    echo "📄 Logs in $CONSOLE_LOGS_DIR:"
    ls -1t "$CONSOLE_LOGS_DIR"
}


# ==============================================================================
# Personal Edge Workspace Isolation
# ==============================================================================
personal_edge_workspace() {
    local personal_profile_dir="${HOME}/.config/personal_edge_profile"
    
    if [[ ! -d "${personal_profile_dir}" ]]; then
        echo "Initializing air-gapped personal environment..."
        mkdir -p "${personal_profile_dir}"
    fi

    # Launch Edge with a physically isolated user-data directory.
    # --process-per-site optimizes footprint for the 24GB M5 unified memory.
    open -na "Microsoft Edge" --args \
        --user-data-dir="${personal_profile_dir}" \
        --process-per-site \
        --no-first-run
}

# ==============================================================================
# Google Chrome
# ==============================================================================
personal_chrome_workspace() {
    local chrome_profile_dir="${HOME}/.config/personal_chrome_profile"
    
    if [[ ! -d "${chrome_profile_dir}" ]]; then
        echo "Initializing air-gapped personal Chrome environment..."
        mkdir -p "${chrome_profile_dir}"
    fi

    # Launch Chrome with a physically isolated user-data directory.
    # --process-per-site optimizes footprint for the 24GB M5 unified memory.
    open -na "Google Chrome" --args \
        --user-data-dir="${chrome_profile_dir}" \
        --process-per-site \
        --no-first-run
}

# ==============================================================================
# Vivaldi
# ==============================================================================
personal_vivaldi_workspace() {
    local vivaldi_profile_dir="${HOME}/.config/personal_vivaldi_profile"

    if [[ ! -d "${vivaldi_profile_dir}" ]]; then
        echo "Initializing air-gapped personal Vivaldi environment..."
        mkdir -p "${vivaldi_profile_dir}"
    fi

    # Launch Vivaldi with a physically isolated user-data directory.
    open -na "Vivaldi" --args \
        --user-data-dir="${vivaldi_profile_dir}" \
        --process-per-site \
        --no-first-run
}

# ==============================================================================
# Ephemeral Browser Testing Workspaces (Automated Teardown)
#
# To execute a single-use testing browser on macOS, construct a 
# temporary directory (mktemp) at runtime, point Chromium directly to that path 
# as its isolate --user-data-dir, and bind a Bash trap or blocking wait loop 
# that nukes the directory the instant the browser process terminates.
# ==============================================================================

# Generic throwaway Google Chrome instance
test_workspace_chrome() {
    local target_url="${1:-about:blank}"
    local tmp_dir

    # Create a unique temporary directory in RAM/tmp space
    tmp_dir=$(mktemp -d -t "chrome_ephemeral_XXXXXX") || {
        echo "[-] Failed to allocate temporary profile directory." >&2
        return 1
    }

    echo "[+] Initializing pristine, throwaway Chrome test environment..."
    echo "[+] Profile Path: ${tmp_dir}"

    # Background a waiter subshell: shell returns immediately; profile is
    # nuked when that Chrome process exits.
    (
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
            --user-data-dir="${tmp_dir}" \
            --no-first-run \
            --no-default-browser-check \
            --disable-sync \
            --process-per-site \
            "${target_url}" &>/dev/null
        rm -rf "${tmp_dir}"
    ) &
    disown $!
    echo "[+] Chrome launched in background (cleanup on exit)."
}

# Generic throwaway Microsoft Edge instance with deterministic window geometry
test_workspace_edge() {
    local target_url="${1:-about:blank}"
    local tmp_dir

    tmp_dir=$(mktemp -d -t "edge_ephemeral_XXXXXX") || {
        echo "[-] Failed to allocate temporary profile directory." >&2
        return 1
    }

    echo "[+] Initializing pristine, throwaway Edge test environment..."
    echo "[+] Profile Path: ${tmp_dir}"

    # Background a waiter subshell: shell returns immediately; profile is
    # nuked when that Edge process exits. Geometry + high-efficiency flags
    # preserved for the M5 footprint.
    (
        "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge" \
            --user-data-dir="${tmp_dir}" \
            --window-size=1195,1113 \
            --no-first-run \
            --no-default-browser-check \
            --disable-sync \
            --process-per-site \
            --enable-features=high-efficiency-mode \
            "${target_url}" &>/dev/null
        rm -rf "${tmp_dir}"
    ) &
    disown $!
    echo "[+] Edge launched in background (cleanup on exit)."
}

# Generic throwaway Vivaldi instance
test_workspace_vivaldi() {
    local target_url="${1:-about:blank}"
    local tmp_dir

    tmp_dir=$(mktemp -d -t "vivaldi_ephemeral_XXXXXX") || {
        echo "[-] Failed to allocate temporary profile directory." >&2
        return 1
    }

    echo "[+] Initializing pristine, throwaway Vivaldi test environment..."
    echo "[+] Profile Path: ${tmp_dir}"

    (
        "/Applications/Vivaldi.app/Contents/MacOS/Vivaldi" \
            --user-data-dir="${tmp_dir}" \
            --no-first-run \
            --no-default-browser-check \
            --disable-sync \
            --process-per-site \
            "${target_url}" &>/dev/null
        rm -rf "${tmp_dir}"
    ) &
    disown $!
    echo "[+] Vivaldi launched in background (cleanup on exit)."
}


#==============================================#
# Function: check_cloud_auth (alias: cloudauth)
# Purpose: One-shot identity check across Azure/GCP/AWS
#==============================================#
check_cloud_auth() {
    local BLUE='\033[0;34m'
    local NC='\033[0m'

    echo -e "${BLUE}--- Cloud Identity Status ---${NC}"

    if declare -F az_auth_status &>/dev/null; then
        az_auth_status --line
    else
        echo "Azure:    (az helpers not loaded)"
    fi

    if declare -F gcp_auth_status &>/dev/null; then
        gcp_auth_status --line
    else
        echo "GCP:      (gcp helpers not loaded)"
    fi

    if declare -F aws_auth_status &>/dev/null; then
        aws_auth_status --line
    else
        echo "AWS:      (aws helpers not loaded)"
    fi

    echo -e "${BLUE}------------------------------------${NC}"
}

alias cloudauth='check_cloud_auth'