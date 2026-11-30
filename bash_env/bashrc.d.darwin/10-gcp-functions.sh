###############################################################################
### GCP Authentication and Utilities
### File: .bashrc.d/10-gcp-functions.sh
### Purpose:
###   Simplify GCP user + ADC authentication (no SA impersonation)
###   Assumes environment variables are set in ~/.bash_environment.sh
### Created by Karl Vietmeier
### License: Apache 2.0
###############################################################################

# ====================================================================================
# Stale key-file guard
# GOOGLE_APPLICATION_CREDENTIALS wins over ADC for Go SDKs / terraform.
# A retired project key causes opaque 403s.
# Darwin auth: user login + plain ADC — no SA impersonation.
# ====================================================================================
_gcp_clear_stale_keyfile_creds() {
    local gac="${GOOGLE_APPLICATION_CREDENTIALS:-}"
    [[ -z "$gac" ]] && return 0

    local key_project=""
    if [[ -f "$gac" ]] && command -v python3 &>/dev/null; then
        key_project=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("project_id",""))' "$gac" 2>/dev/null || true)
    fi

    local expected="${GCP_PROJECT_ID:-${GCP_DEFAULT_PROJECT:-}}"
    if [[ -n "$expected" && -n "$key_project" && "$key_project" == "$expected" ]]; then
        return 0
    fi

    echo "[!] Unsetting GOOGLE_APPLICATION_CREDENTIALS (overrides ADC)." >&2
    if [[ -n "$key_project" ]]; then
        echo "    key project=[${key_project}] expected=[${expected:-unset}] file=[${gac}]" >&2
    else
        echo "    file=[${gac}] (missing, unreadable, or no project_id)" >&2
    fi
    unset GOOGLE_APPLICATION_CREDENTIALS
}

# True when ADC is the old impersonated-SA form (peers use plain authorized_user).
_gcp_adc_is_impersonated() {
    local adc="${CLOUDSDK_CONFIG:-$HOME/.config/gcloud}/application_default_credentials.json"
    [[ -f "$adc" ]] || return 1
    grep -q '"impersonated_service_account"' "$adc" 2>/dev/null
}

# Run on shell source so new sessions cannot inherit a dead key export.
_gcp_clear_stale_keyfile_creds

# ====================================================================================
# gcp_authenticate - User gcloud login + plain ADC (no SA impersonation)
# Sourced via environment variables in ~/.bash_environment.sh
# ====================================================================================

gcp_authenticate() {
    # 1. Validate environment inputs
    if [[ -z "${GCP_PROJECT_ID:-}" ]]; then
        echo "[-] Error: GCP_PROJECT_ID is missing from environment." >&2
        return 1
    fi

    echo "[+] Initializing GCP authentication (user + ADC, no impersonation)..."

    # 2. Clear file overrides that bypass ADC lookup
    _gcp_clear_stale_keyfile_creds
    echo "> Executing: unset GOOGLE_APPLICATION_CREDENTIALS GCP_DEFAULT_PROJECT"
    unset GOOGLE_APPLICATION_CREDENTIALS GCP_DEFAULT_PROJECT

    # 3. Drop any leftover CLI impersonation from older gcplogin runs
    echo "> Executing: gcloud config unset auth/impersonate_service_account"
    gcloud config unset auth/impersonate_service_account &>/dev/null

    local ACTIVE_ACCOUNT need_user=0 need_adc=0
    echo "> Executing: gcloud auth list --filter=status:ACTIVE --format=value(account)"
    ACTIVE_ACCOUNT=$(gcloud auth list --filter="status:ACTIVE" --format="value(account)" 2>/dev/null | head -n 1)

    # "ACTIVE" in auth list does not mean the refresh token is still valid.
    echo "> Executing: gcloud auth print-access-token"
    if [[ -z "$ACTIVE_ACCOUNT" ]] || ! gcloud auth print-access-token &>/dev/null; then
        need_user=1
    else
        echo "[+] Found valid user identity: [${ACTIVE_ACCOUNT}]."
    fi

    echo "> Executing: gcloud auth application-default print-access-token"
    if ! gcloud auth application-default print-access-token &>/dev/null; then
        need_adc=1
        echo "[!] ADC token missing or expired."
    elif _gcp_adc_is_impersonated; then
        need_adc=1
        echo "[!] ADC is still impersonated_service_account — will replace with plain user ADC."
    else
        echo "[+] Found valid plain Application Default Credentials (ADC)."
    fi

    # One browser when possible: --update-adc writes CLI creds + ADC together.
    # ADC-only login only if the user token is already good.
    if [[ "$need_user" -eq 1 ]]; then
        echo "[!] gcloud user credentials missing or expired. One login for CLI + ADC..."
        echo "> Executing: gcloud auth login --update-adc"
        if ! gcloud auth login --update-adc; then
            echo "[-] Error: Interactive user login failed." >&2
            return 1
        fi
        echo "> Executing: gcloud auth list --filter=status:ACTIVE --format=value(account)"
        ACTIVE_ACCOUNT=$(gcloud auth list --filter="status:ACTIVE" --format="value(account)" 2>/dev/null | head -n 1)
        echo "> Executing: gcloud auth print-access-token"
        if [[ -z "$ACTIVE_ACCOUNT" ]] || ! gcloud auth print-access-token &>/dev/null; then
            echo "[-] Error: User login completed but credentials are still unusable." >&2
            return 1
        fi
        need_adc=0
    elif [[ "$need_adc" -eq 1 ]]; then
        echo "> Executing: gcloud auth application-default login"
        if ! gcloud auth application-default login; then
            echo "[-] Error: Application Default Credentials initialization failed." >&2
            return 1
        fi
    fi

    if [[ "$need_user" -eq 1 || "$need_adc" -eq 1 ]]; then
        echo "> Executing: gcloud auth application-default set-quota-project ${GCP_PROJECT_ID}"
        gcloud auth application-default set-quota-project "${GCP_PROJECT_ID}" &>/dev/null
    fi

    # Explicitly bind account + project — do not set auth/impersonate_service_account
    echo "> Executing: gcloud config set account ${ACTIVE_ACCOUNT}"
    gcloud config set account "${ACTIVE_ACCOUNT}" &>/dev/null
    echo "> Executing: gcloud config set project ${GCP_PROJECT_ID}"
    gcloud config set project "${GCP_PROJECT_ID}" &>/dev/null

    echo "[+] Auth ready: user [${ACTIVE_ACCOUNT}], plain ADC, project [${GCP_PROJECT_ID}], no impersonation."
}

# ====================================================================================
# gcp_deauth - Identity Demobilization
# ====================================================================================
gcp_deauth() {
    echo "[!] Demobilizing local Google Cloud authentication matrix..."

    gcloud config unset auth/impersonate_service_account &>/dev/null
    gcloud config unset project &>/dev/null

    gcloud auth application-default revoke --quiet &>/dev/null
    gcloud auth revoke --all --quiet &>/dev/null

    echo "[+] Local auth states purged. Context cleared successfully."
}

# ====================================================================================
# Telemetry, Tokens, & State Auditing
# ====================================================================================

# Lean auth check (alias: gcpauth). Use --line for cloudauth one-liner mode.
# Validates user refresh token — "ACTIVE" in auth list is not enough.
gcp_auth_status() {
    local line_mode=0
    [[ "${1:-}" == "--line" ]] && line_mode=1

    local GREEN='\033[0;32m' ORANGE='\033[0;33m' RED='\033[0;31m' NC='\033[0m'

    if ! command -v gcloud &>/dev/null; then
        if [[ $line_mode -eq 1 ]]; then
            echo -e "GCP:      ${RED}CLI not found${NC}"
        else
            echo "GCP: gcloud CLI not found"
        fi
        return 1
    fi

    local account project token_ok=0 sa=""
    account=$(gcloud config get-value account 2>/dev/null)
    project=$(gcloud config get-value project 2>/dev/null)
    local saved_impersonate
    saved_impersonate=$(gcloud config get-value auth/impersonate_service_account 2>/dev/null)
    if [[ -n "$saved_impersonate" && "$saved_impersonate" != "(unset)" ]]; then
        sa="$saved_impersonate"
    fi
    gcloud config unset auth/impersonate_service_account &>/dev/null
    if gcloud auth print-access-token &>/dev/null; then
        token_ok=1
    fi
    if [[ -n "$sa" ]]; then
        gcloud config set auth/impersonate_service_account "$sa" &>/dev/null
    fi

    if [[ $line_mode -eq 1 ]]; then
        echo -ne "GCP:      "
        if [[ $token_ok -eq 1 && -n "$account" ]]; then
            echo -e "${GREEN}${account}${NC} (Proj: ${project:-none})"
        else
            echo -e "${ORANGE}Not logged in / token expired (gcplogin)${NC}"
        fi
        return 0
    fi

    echo "========================================================"
    echo "               GCP AUTHENTICATION STATUS                "
    echo "========================================================"
    echo "Account : ${account:-none}"
    echo "Project : ${project:-none}"
    if [[ -n "$sa" ]]; then
        echo "SA      : ${sa} (leftover impersonation — gcplogin clears this)"
    else
        echo "SA      : (none)"
    fi
    if [[ -n "${GOOGLE_APPLICATION_CREDENTIALS:-}" ]]; then
        echo -e "GAC     : ${ORANGE}${GOOGLE_APPLICATION_CREDENTIALS}${NC} (overrides ADC — unset unless intentional)"
    else
        echo "GAC     : (unset — using ADC)"
    fi
    if [[ $token_ok -eq 1 ]]; then
        echo -e "User token: ${GREEN}valid${NC}"
    else
        echo -e "User token: ${ORANGE}missing/expired — run gcplogin${NC}"
    fi
    echo "========================================================"
}

gcp_status() {
    gcp_auth_status
}

gcp_get_project() {
    local CURRENT_PRJ
    CURRENT_PRJ=$(gcloud config get-value project 2>/dev/null)
    echo "The current active project is: [${CURRENT_PRJ:-NONE}]"
}

gcp_get_core_acct() {
    local CURRENT_ACC
    CURRENT_ACC=$(gcloud config get-value account 2>/dev/null)
    echo "Running as: [${CURRENT_ACC:-NONE}]"
}

gcp_get_access_token() {
    local ACCESS_TOKEN
    ACCESS_TOKEN=$(gcloud auth application-default print-access-token 2>/dev/null)
    echo "Current Access Token: ${ACCESS_TOKEN:-TOKEN RESOLUTION FAILED}"
}

# ====================================================================================
# Context & Workspace Named Profile Management
# ====================================================================================

gcp_configurations() {
    echo "[+] Scanning local gcloud named profile workspaces..."
    gcloud config configurations list
}

gcp_config_active() {
    local ACTIVE_CONF
    ACTIVE_CONF=$(gcloud config configurations list --filter="is_active=true" --format="value(name)" 2>/dev/null)
    echo "Current active gcloud configuration: [${ACTIVE_CONF:-default}]"
}

# Usage: gcp_set_config <configuration-name>
gcp_set_config() {
    local CONFIG_NAME=$1
    if [[ -z "$CONFIG_NAME" ]]; then
        echo "[-] Error: Missing configuration name."
        echo "    Usage: gcp_set_config <configuration-name>"
        return 1
    fi

    echo "[+] Switching active gcloud workspace configuration profile to: [$CONFIG_NAME]"

    local ATTEMPT_OUT
    ATTEMPT_OUT=$(gcloud config configurations activate "$CONFIG_NAME" 2>&1)
    if [[ $? -ne 0 ]]; then
        echo "[-] Error: Failed to activate configuration workspace."
        echo "    API Details: $ATTEMPT_OUT"
        return 1
    fi

    echo "[+] Active workspace context locked to: [$CONFIG_NAME]"
}

# ====================================================================================
# Optimized Google Cloud Platform Alias Matrix
# ====================================================================================

if command -v gcloud &>/dev/null; then
    alias gcplogin='gcp_authenticate'
    alias gcplogout='gcp_deauth'
    alias gcpauth='gcp_auth_status'
    alias gcpuser='gcp_get_core_acct'
    alias gcptoken='gcp_get_access_token'
    alias gcproles='gcp_check_roles'

    alias gcproj='gcp_get_project'
    alias gcpconfigs='gcp_configurations'
    alias gcpconfig='gcp_config_active'
    alias gcpconfigset='gcp_set_config'
else
    echo "[-] Warning: gcloud binary client not found. GCP shell extensions bypassed."
fi
