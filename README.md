# system-tools

- Utilities and shell/PowerShell environment for laptops and lab hosts.
- Post install bootstrap scripts — not a substitute for Ansible or `cloud-init`.

## What's here

| Path | Purpose |
|------|---------|
| `bash_env/` | Modular Bash env (`bashrc.d.darwin` / `bashrc.d.linux`) and lab VM drop-in bashrcs |
| `powershell/` | Profile, Windows/WSL workstation setup, AD helpers. Cloud PS lives in `cloud-tools` |
| `*.sh` (repo root) | Installers + one-shots: lab base, cloud SDKs, bench bootstrap, users, WSL XDG, etc. |

More detail for the Bash stack: [`bash_env/README.md`](bash_env/README.md).

## Which bootstrap?

These are **different jobs**, not duplicates. Soft overlap only at “install some packages on Linux.”

| Scenario | Script | What it does |
|----------|--------|--------------|
| Proxmox / Rocky / Ubuntu **bench client** (fio, iperf, elbencho, sockperf, labuser, chrony, guest agent) | `initial_system_configuration.sh [--proxmox]` | Heavy perf bootstrap |
| Lima / demo VM **comfort only** (vim, git, tmux, jq, …) | `install_lab_base_universal.sh` | Lean base; **no** compile suite |
| Need **az / aws / gcloud / terraform** | `install_cloud_sdks_universal.sh` | Cloud CLIs (after lab base or on a laptop) |
| Laptop / WSL personal Bash stack | `bash_env/bashrc.d.*` (+ optional `bash_env/rehydrate_repo.sh`) | Dotfiles / helpers, not OS bootstrap |
| Lab VM lean prompt only | `bash_env/server_bashrc_files/bashrc_lab_server.sh` | Drop-in `~/.bashrc`, not an installer |
| WSL browser auth | `wsl_xdg_setup.sh` | `xdg-open` → Windows browser |
| Multi lab accounts on a bastion | `add_labusers.sh` | Users/keys, not packages |
| Windows lab server | `powershell/ServerSetups/SetupServerOS.ps1` | Windows baseline |

**Rule of thumb**

- Proxmox Rocky bench box → `sudo ./initial_system_configuration.sh --proxmox`
- Lima / light demo → `./install_lab_base_universal.sh` (add cloud SDKs only if the demo needs them)
- Day-to-day Mac/WSL → `bash_env/bashrc.d.*`, not `initial_system_configuration.sh`

### Bench bootstrap notes (`initial_system_configuration.sh`)

- **Idempotent source builds:** skips tools that already have `/root/git/<name>/.build_success`; failed builds delete the tree so a re-run retries.
- **Proxmox / QEMU:** auto-detects `qemu`/`kvm`, or pass `--proxmox` / `PROXMOX=1` when detection is wrong. Installs/enables `qemu-guest-agent` and writes `/etc/lab-env-tag` → prompt `[ProxVM]` (guests cannot tell Proxmox from other KVM).
- **Rocky / RHEL elbencho:** needs `rpm-build` (+ `libarchive`); builds with `S3_SUPPORT=1 S3_AWSCRT=1`. Do **not** export `OPENSSL_LIBRARIES=/usr/lib64` — that breaks AWS CRT cmake (`OpenSSL::Crypto` include path `/include`).
- **Chrony:** full rewrite each run (safe to re-run). Log: `/tmp/compiletools-out.log`.

Related multi-cloud cloud-init path (separate repo): `Terraform/scripts/cloud-init/lab_bootstrap.sh` — keep elbencho/OpenSSL behaviour in sync if you change this script.

---

## macOS (Darwin) Bash Environment Setup

```shell
bash_env/bashrc.d.darwin
```

Modular Bash for **macOS Apple Silicon (Darwin)** with Linux/cloud VM support. Focused on **AWS**, **GCP**, **Azure**, and **Terraform** lab workflows.

---

### Architecture & Directory Layout

Install entry points under `$HOME` and modular configs in `~/.bashrc.d/`:

```text
~/.bash_environment.sh            # Private/sensitive local variables (not committed)
~/.bashrc                         # Main shell initialization file
~/.bashrc.d/
├── 01-set-env_variables.sh       # Paths, Homebrew, environment tagging
├── 02-terminal-settings.sh       # History, prompt (PS1), terminal titles
├── 03-utility-functions.sh       # IP lookup, browser isolation, cloudauth
├── 04-terminal-mux.sh            # Tmux and Screen aliases
├── 10-gcp-functions.sh           # GCP IAM, ADC authentication, profiles
├── 11-gcp-utilities.sh           # GCP Compute, VPC, route helpers
├── 12-aws-functions.sh           # AWS SSO authentication
├── 13-azure-functions.sh         # Azure SP auth & resource listing
├── 14-terraform-utilities.sh     # Terraform wrappers and state cleaning
├── 15-iterm-session-tools.sh     # iTerm2 log cleanup / archive
└── 20-set-aliases.sh             # Core aliases and navigation shortcuts
```

---

### Installation & Setup

#### 1. Environment file

Create `~/.bash_environment.sh` for secrets and defaults (placeholders only in docs):

```bash
export GCP_PROJECT_ID="your-gcp-project-id"
export GCP_SA_EMAIL="your-sa@project.iam.gserviceaccount.com"
export AZURE_CLIENT_ID="your-azure-app-id"
export AZURE_CLIENT_SECRET="your-azure-client-secret"
export AZURE_TENANT_ID="your-tenant-id"
export AZURE_SUBSCRIPTION_ID="your-sub-id"
export AZURE_SUBSCRIPTION_NAME="your-sub-display-name"   # optional
# After editing: source ~/.bash_environment.sh && azlogin
```

#### 2. Source configuration

In `$HOME/.bashrc` or `$HOME/.bash_profile`:

```bash
if [ -d "$HOME/.bashrc.d" ]; then
    for file in "$HOME/.bashrc.d"/*.sh; do
        [ -r "$file" ] && source "$file"
    done
fi
```

---

## Component breakdown

### General utilities

* Homebrew paths (`/opt/homebrew`) and GNU `coreutils` (`gls`, `gdircolors`)
* Environment tag: macOS `[Local]` or AWS/GCP/Azure VM
* `myip` / `get_my_ip` — public IP via ipinfo.io → `$MYIP`
* `cato_ip` — prints Cato VPN IP only (`10.241…`)

### Session & terminal logging

* Asciinema: `logson`, `logsoff`, `listlogs`
* iTerm2: `terminal_log view|archive|compress|rg`

### Isolated browsers

Separate Chrome/Edge/Vivaldi profiles (personal + ephemeral).

- macOS (`bashrc.d`): `pedge`/`pchrome`/`pvivaldi` - dedicated personal profiles; `chrome_isol`/`edge_isol`/`vivaldi_isol` - ephemeral TEMP profiles (background launch, purge on exit)
- Windows (`powershell/Profile/BrowserFunctions.ps1`): same aliases - personal under `%LOCALAPPDATA%`, ephemeral under `%TEMP%` with detached cleanup daemon.

### Multi-cloud auth & ops

- `gcplogin`/`gcplogout` — ADC, project, SA impersonation
- `gcplabvms <start|stop|resume|list>` — lab/gateway VM batches
- `gcporphan` — orphaned routes
- `awslogin <profile_or_shortcut>` — AWS SSO
- `awswho`/`awspurge` — identity/cache cleanup
- `azlogin`, `azvms`, `azvnets`, `azsubnets`, `azdisks`
- `cloudauth` — one-shot Azure/GCP/AWS identity check

### Terraform helpers

- `tfapply`/`tfplan`/`tfdestroy` — auto `-var-file` for `*.tfvars`
- `tfclean` — purge `.terraform`/state and re-init
- `tf_all` — common output helpers (mgmt URLs, IPs)
- `cleantform_state [dir]` — recursive state/`.terraform` clean
