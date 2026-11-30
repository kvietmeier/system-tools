## Bash Environment Setup (WSL/Linux + macOS/Darwin)

Personal Bash environment for WSL, Linux, and macOS (Apple Silicon) DevOps workstations: modular configs, aliases, and cloud/Terraform helpers.

* Primary shell is **Bash** (Homebrew bash recommended on macOS).
* Platform modules: `bashrc.d.linux/` and `bashrc.d.darwin/`.
* Cloud providers: AWS, GCP, Azure — plus Terraform lab helpers.
* Light/dark terminal color schemes; `ssh/config` templates for lab use.
* Prompt tag shows where the host is running:

  ```shell
  user@host [WSL] :~$
  user@host [GCP] :~$
  user@host [ProxVM] :~$
  user@host [Local] :~$
  ```

**Private env file:** copy `common/bash_environment.example` → `~/.bash_environment.sh` and fill locally. The real file is gitignored.

**Publishing / `update_repo.sh`:** default syncs `~/.bashrc.d` → `bashrc.d.darwin` or `bashrc.d.linux`; `--all` also refreshes `common/` and writes a scrubbed `bash_environment.example`. It **skips** `05-vastcloud-functions.sh`. Still review diffs before commit: strip Polaris/`vastcloud` sync, real SSO profile names, and lab IPs (public GitHub vs internal GitLab split).

**Darwin GCP:** `gcplogin` uses user login + plain ADC (no SA impersonation). Lima helpers include `lima-docker` / `lima-docker-stop`.

**Which installer?** These scripts are not interchangeable. Full chooser (bench VM vs Lima comfort vs cloud CLIs vs laptop dotfiles): [root README → Which bootstrap?](../README.md#which-bootstrap).

| Want | Use (repo root unless noted) |
|------|-----|
| Lean Lima / demo packages | `../install_lab_base_universal.sh` |
| Cloud CLIs (az/aws/gcloud/tf) | `../install_cloud_sdks_universal.sh` |
| fio / iperf / elbencho / sockperf bench host | `../initial_system_configuration.sh [--proxmox]` |
| Dotfiles into `$HOME` | `rehydrate_repo.sh` / copy `bashrc.d.*` (this dir) |

**Lab VM drop-in:** `server_bashrc_files/bashrc_lab_server.sh` — lean `~/.bashrc` (cloud-tagged prompt, vi mode, shared history, common aliases) without the full laptop stack. `[ProxVM]` comes from `/etc/lab-env-tag` or QEMU/KVM detection.

```shell
# On the VM:
cp bashrc_lab_server.sh ~/.bashrc && source ~/.bashrc
```

### Lima boxes

| Kind | Examples | Lifecycle |
|------|----------|-----------|
| Durable Linux labs | `aws-env`, `gcp-env` | Keep; bootstrap once; reuse for cloud work |
| Ephemeral macOS bare-node | `MacOS01`, `MacOS_Clean` | **Use once, then wipe** |

```shell
./bash_env/lima/wipe_macos_ephemeral.sh          # MacOS01 + MacOS_Clean
./bash_env/lima/wipe_macos_ephemeral.sh --all-macos
```

**Durable Linux lab-demo boxes** (minimal comfort, not the Mac day-to-day stack):

1. Repo-root `install_lab_base_universal.sh` — vim, git, python3/pip, asciinema, tree, jq, tmux, etc.
2. `server_bashrc_files/bashrc_lab_server.sh` — lean interactive shell only
3. Optional: repo-root `install_cloud_sdks_universal.sh` when a demo needs AWS/GCP/Azure/TF
4. Do **not** run full `rehydrate_repo.sh` / `bashrc.d.*` into Lima unless you want the laptop suite
5. iTerm2 Dynamic Profiles: `iterm2/lima-vms.json` → `~/Library/Application Support/iTerm2/DynamicProfiles/`

```shell
# from repo root
cp bash_env/iterm2/lima-vms.json \
  ~/Library/Application\ Support/iTerm2/DynamicProfiles/lima-vms.json

./install_lab_base_universal.sh --verbose \
  --dotfiles ./bash_env/common \
  --configure-git
```

---
### Sharing with colleagues who use zsh (porting notes)
---

This stack is **Bash-first**. Do not source `bashrc.d.*` wholesale from `~/.zshrc`.

**Safe to reuse with light edits:**

* `10`–`14` GCP / AWS / Azure / Terraform helpers
* Most of `03` utility functions and `20` aliases
* Private secrets / maps from `~/.bash_environment.sh` — exports are fine; associative arrays need a small syntax tweak

**Must rewrite for zsh** (shell integration):

| Bash piece | Why it fails in zsh | zsh direction |
|------------|---------------------|---------------|
| Loader (`.bash_profile` → `~/.bashrc.d/*`) | Different startup files | `~/.zshrc` + `for f in ~/.zshrc.d/*; do source "$f"; done` |
| `02-terminal-settings.sh` | `shopt`, `bind`, `PROMPT_COMMAND`, bash `PS1` | `setopt`, `bindkey`, `precmd`, `%n %m %~` |
| Bash completion | `bash_completion.sh` | `compinit` |
| `shopt -s nullglob` | No `shopt` | `setopt nullglob` or `(N)` |
| `declare -gA MAP=(...)` | Bash declare flags | `typeset -gA MAP=(...)` |
| `"${!MAP[@]}"` | Bash keys expansion | `"${(k)MAP[@]}"` |

Suggested: keep Bash modules as source of truth for cloud functions; thin `~/.zshrc` that sources helpers only (skip `02` / bash completion); zsh-native prompt/history.

---
### Files
---

```text
# Repo root (installers live here)
install_lab_base_universal.sh
install_cloud_sdks_universal.sh
initial_system_configuration.sh

bash_env/
│
├─ common/               # Shared dotfiles (bashrc, aliases, vimrc, tmux, gitconfig templates)
├─ update_repo.sh        # Sync ~/.bashrc.d into this tree (scrub before publish)
├─ rehydrate_repo.sh
├─ git_setup.sh / git_clone.sh / git_sync.sh   # under common/
│
├─ server_bashrc_files/  # Drop-in ~/.bashrc for cloud/lab VMs
├─ ssh/                  # SSH client config templates
├─ lima/                 # Ephemeral macOS wipe helpers
├─ iterm2/               # Dynamic profile JSON for Lima labs
│
├─ bashrc.d.linux/       # Modular scripts for WSL/Linux
└─ bashrc.d.darwin/      # Modular scripts for macOS
   ├─ 01-set-env_variables.sh
   ├─ 02-terminal-settings.sh
   ├─ 03-utility-functions.sh
   ├─ 04-terminal-multiplexers.sh
   ├─ 10–14 cloud / Terraform helpers
   ├─ 15-iterm-session-log-functions.sh
   └─ 20-set-aliases.sh
```

```text
Terminal → ~/.bashrc → sources ~/.bashrc.d/*.sh
         → AWS / GCP / Azure / Terraform helpers + aliases
```
