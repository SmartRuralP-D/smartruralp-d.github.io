#!/usr/bin/env bash

set -euo pipefail

required_failures=0
degraded_count=0
info_count=0
pass_count=0

print_section() {
    local title="$1"

    printf '\n%s\n' "$title"
    printf '%*s\n' "${#title}" '' | tr ' ' '-'
}

emit_status() {
    local level="$1"
    local label="$2"
    local detail="$3"

    printf '%-9s %-26s %s\n' "$level" "$label" "$detail"
}

record_pass() {
    local label="$1"
    local detail="$2"

    emit_status "PASS" "$label" "$detail"
    pass_count=$((pass_count + 1))
}

record_info() {
    local label="$1"
    local detail="$2"

    emit_status "INFO" "$label" "$detail"
    info_count=$((info_count + 1))
}

record_degraded() {
    local label="$1"
    local detail="$2"

    emit_status "DEGRADED" "$label" "$detail"
    degraded_count=$((degraded_count + 1))
}

record_fail() {
    local label="$1"
    local detail="$2"

    emit_status "FAIL" "$label" "$detail"
    required_failures=$((required_failures + 1))
}

record_by_criticality() {
    local criticality="$1"
    local label="$2"
    local detail="$3"

    case "$criticality" in
        required) record_fail "$label" "$detail" ;;
        degraded) record_degraded "$label" "$detail" ;;
        optional|info) record_info "$label" "$detail" ;;
        *)
            record_fail "$label" "unsupported criticality: $criticality"
            ;;
    esac
}

command_exists() {
    command -v "$1" >/dev/null 2>&1
}

dir_has_entries() {
    local dir="$1"

    find "$dir" -mindepth 1 -print -quit | grep -q .
}

first_line() {
    sed -n '1p'
}

tool_version() {
    local label="$1"
    local criticality="$2"
    local command_name="$3"
    shift 3

    if ! command_exists "$command_name"; then
        record_by_criticality "$criticality" "$label" "missing executable ${command_name}"
        return 1
    fi

    local version
    if ! version="$("$@" 2>&1 | first_line)"; then
        record_by_criticality "$criticality" "$label" "version command failed"
        if [[ "$criticality" == degraded ]]; then
            return 0
        fi
        return 1
    fi

    record_pass "$label" "$version"
}

tool_version_shellcheck() {
    if ! command_exists shellcheck; then
        record_fail "ShellCheck" "missing executable shellcheck"
        return 1
    fi

    local version_output
    local version
    if ! version_output="$(shellcheck --version 2>&1)"; then
        record_fail "ShellCheck" "version command failed"
        return 1
    fi

    version="$(printf '%s\n' "$version_output" | sed -n '2p')"
    if [[ -z "$version" ]]; then
        record_fail "ShellCheck" "version command failed"
        return 1
    fi

    record_pass "ShellCheck" "$version"
}

run_check() {
    local label="$1"
    local criticality="$2"
    local success_detail="$3"
    local failure_detail="$4"
    shift 4

    if "$@" >/dev/null 2>&1; then
        record_pass "$label" "$success_detail"
    else
        record_by_criticality "$criticality" "$label" "$failure_detail"
    fi
}

dir_writable_status() {
    local label="$1"
    local dir="$2"
    local criticality="$3"
    local probe="$dir/.doctor-write-check"

    if [[ ! -d "$dir" ]]; then
        record_by_criticality "$criticality" "$label" "missing directory ${dir}"
        return
    fi

    if touch "$probe" 2>/dev/null; then
        rm -f "$probe"
        record_pass "$label" "writable (${dir})"
    else
        record_by_criticality "$criticality" "$label" "not writable (${dir})"
    fi
}

file_writable_status() {
    local label="$1"
    local file="$2"
    local criticality="$3"
    local dir
    dir="$(dirname "$file")"

    if [[ ! -d "$dir" ]]; then
        record_by_criticality "$criticality" "$label" "missing directory ${dir}"
        return
    fi

    if [[ ! -e "$file" ]] && ! touch "$file" 2>/dev/null; then
        record_by_criticality "$criticality" "$label" "cannot create ${file}"
        return
    fi

    if [[ -w "$file" ]]; then
        record_pass "$label" "writable (${file})"
    else
        record_by_criticality "$criticality" "$label" "not writable (${file})"
    fi
}

readonly_dir_status() {
    local label="$1"
    local dir="$2"
    local criticality="$3"

    if [[ ! -d "$dir" ]]; then
        record_by_criticality "$criticality" "$label" "missing directory ${dir}"
        return
    fi

    if [[ -w "$dir" ]]; then
        record_fail "$label" "expected read-only directory, found writable (${dir})"
    else
        record_pass "$label" "read-only (${dir})"
    fi
}

repo_root="${DEVCONTAINER_REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
devcontainer_home="${SMART_RURAL_DEVCONTAINER_HOME:-${repo_root}/.devcontainer}"
expected_user="${DEVCONTAINER_EXPECTED_USER:-vscode}"
actual_user="${DEVCONTAINER_ACTUAL_USER:-$(id -un)}"
actual_uid="${DEVCONTAINER_ACTUAL_UID:-$(id -u)}"
actual_gid="${DEVCONTAINER_ACTUAL_GID:-$(id -g)}"
history_dir="${DEVCONTAINER_HISTORY_DIR:-/commandhistory}"
expected_zdotdir="${DEVCONTAINER_EXPECTED_ZDOTDIR:-/home/vscode/.config/smartrural-zsh}"
oh_my_zsh_dir="${OH_MY_ZSH_DIR:-/opt/oh-my-zsh}"
powerlevel10k_dir="${POWERLEVEL10K_DIR:-${oh_my_zsh_dir}/custom/themes/powerlevel10k}"
expected_timezone="${DEVCONTAINER_EXPECTED_TZ:-America/Recife}"
expected_lang="${DEVCONTAINER_EXPECTED_LANG:-C.UTF-8}"
expected_lc_all="${DEVCONTAINER_EXPECTED_LC_ALL:-C.UTF-8}"
expected_local_workspace_folder="${DEVCONTAINER_EXPECTED_LOCAL_WORKSPACE_FOLDER:-set}"
timezone_file="${DEVCONTAINER_TIMEZONE_FILE:-/etc/timezone}"
configured_shell="${DEVCONTAINER_SHELL:-bash}"
lifecycle_phase="${DEVCONTAINER_LIFECYCLE_PHASE:-runtime}"
if [[ -z "$configured_shell" ]]; then
    configured_shell="bash"
fi

login_shell="$(
    if [[ -n "${DEVCONTAINER_LOGIN_SHELL_OVERRIDE:-}" ]]; then
        printf '%s\n' "$DEVCONTAINER_LOGIN_SHELL_OVERRIDE"
    else
        getent passwd "$actual_user" | awk -F: '{print $7}'
    fi
)"

print_section "Environment"
if [[ "$(uname -s)" == "Linux" ]]; then
    record_pass "OS" "$(uname -s)"
else
    record_fail "OS" "expected Linux, found $(uname -s)"
fi

dpkg_arch="$(dpkg --print-architecture 2>/dev/null || echo unavailable)"
arch_label="$(uname -m)"
case "$arch_label:$dpkg_arch" in
    x86_64:amd64|aarch64:arm64|arm64:arm64) record_pass "Architecture" "${arch_label} / ${dpkg_arch}" ;;
    *) record_fail "Architecture" "unsupported architecture ${arch_label} / ${dpkg_arch}" ;;
esac

if [[ "$actual_user" == "$expected_user" ]]; then
    record_pass "Development user" "${actual_user} (uid ${actual_uid}, gid ${actual_gid})"
else
    record_fail "Development user" "expected ${expected_user}, found ${actual_user}"
fi

case "$configured_shell" in
    bash|zsh) record_pass "Configured shell" "$configured_shell" ;;
    *) record_fail "Configured shell" "unsupported DEVCONTAINER_SHELL ${configured_shell}" ;;
esac

expected_login_shell="/bin/bash"
if [[ "$configured_shell" == "zsh" ]]; then
    expected_login_shell="/usr/bin/zsh"
fi

if [[ "$login_shell" == "$expected_login_shell" ]]; then
    record_pass "Login shell" "$login_shell"
elif [[ "$lifecycle_phase" == "post-create" ]]; then
    # postStart owns the login-shell mutation. postCreate must still be able to
    # diagnose volumes and imports before that later lifecycle phase runs.
    record_info "Login shell" "expected ${expected_login_shell}, found ${login_shell}; deferred until postStart"
else
    record_fail "Login shell" "expected ${expected_login_shell}, found ${login_shell}"
fi

actual_zdotdir="${ZDOTDIR:-unset}"
if [[ "$configured_shell" == "zsh" ]]; then
    if [[ "$actual_zdotdir" == "$expected_zdotdir" ]]; then
        record_pass "ZDOTDIR" "$actual_zdotdir"
    else
        record_fail "ZDOTDIR" "expected ${expected_zdotdir}, found ${actual_zdotdir}"
    fi
else
    record_info "ZDOTDIR" "$actual_zdotdir"
fi

if [[ "${LANG:-}" == "$expected_lang" ]]; then
    record_pass "LANG" "${LANG:-unset}"
else
    record_fail "LANG" "expected ${expected_lang}, found ${LANG:-unset}"
fi

if [[ "${LC_ALL:-}" == "$expected_lc_all" ]]; then
    record_pass "LC_ALL" "${LC_ALL:-unset}"
else
    record_fail "LC_ALL" "expected ${expected_lc_all}, found ${LC_ALL:-unset}"
fi

locale_line="$(locale 2>/dev/null | sed -n '1p' || true)"
if [[ "$locale_line" == LANG="${expected_lang}"* ]]; then
    record_pass "Locale" "$locale_line"
else
    record_fail "Locale" "unexpected locale output: ${locale_line:-unavailable}"
fi

actual_timezone="${TZ:-$(cat "$timezone_file" 2>/dev/null || echo unknown)}"
if [[ "$actual_timezone" == "$expected_timezone" ]]; then
    record_pass "Timezone name" "$actual_timezone"
else
    record_fail "Timezone name" "expected ${expected_timezone}, found ${actual_timezone}"
fi

etc_timezone="$(cat "$timezone_file" 2>/dev/null || echo unknown)"
if [[ "$etc_timezone" == "$expected_timezone" ]]; then
    record_pass "/etc/timezone" "$etc_timezone"
else
    record_fail "/etc/timezone" "expected ${expected_timezone}, found ${etc_timezone}"
fi

expected_offset="$(TZ="$expected_timezone" date +%:z)"
actual_offset="$(date +%:z)"
if [[ "$actual_offset" == "$expected_offset" ]]; then
    record_pass "Timezone offset" "UTC${actual_offset}"
else
    record_fail "Timezone offset" "expected UTC${expected_offset}, found UTC${actual_offset}"
fi

if [[ -n "${LOCAL_WORKSPACE_FOLDER:-}" ]]; then
    record_pass "LOCAL_WORKSPACE_FOLDER" "$LOCAL_WORKSPACE_FOLDER"
elif [[ "$expected_local_workspace_folder" == "set" ]]; then
    record_fail "LOCAL_WORKSPACE_FOLDER" "missing required workspace path"
else
    record_info "LOCAL_WORKSPACE_FOLDER" "unset"
fi

print_section "Toolchain"
tool_version "Bash" required bash bash --version
tool_version "htop" required htop htop --version
tool_version "Nano" required nano nano --version
tool_version "Vi" required vi vi --version
tool_version "Bubblewrap" required bwrap bwrap --version
tool_version "Zsh" required zsh zsh --version
tool_version "Git" required git git --version
tool_version "GitHub CLI" required gh gh --version
# AGY's upstream amd64 binary currently requires CPU features that are not
# exposed by every virtualized host. Keep installation required, but do not
# block container creation when the executable cannot start on this host.
tool_version "AGY CLI" degraded agy agy --version
tool_version "Docker CLI" required docker docker --version
tool_version "Docker Compose" required docker docker compose version
tool_version "Docker Buildx" required docker docker buildx version
tool_version_shellcheck
tool_version "Codex" required codex codex --version
tool_version "Claude Code" required claude claude --version
tool_version "GPG" degraded gpg gpg --version
tool_version "SSH client" required ssh ssh -V
if command_exists ssh-add; then
    record_pass "ssh-add" "$(command -v ssh-add)"
else
    record_fail "ssh-add" "missing executable ssh-add"
fi
tool_version "curl" required curl curl --version
tool_version "jq" required jq jq --version
tool_version "rsync" required rsync rsync --version
tool_version "tar" required tar tar --version
tool_version "zip" required zip zip -v
tool_version "unzip" required unzip unzip -v
tool_version "wget" required wget wget --version
tool_version "file" required file file --version
tool_version "ping" required ping ping -V
tool_version "ps" required ps ps --version
tool_version "lsof" required lsof lsof -v
tool_version "ip" required ip ip -V
tool_version "tmux" required tmux tmux -V

run_check \
    "sudo" \
    required \
    "sudo -n true succeeded" \
    "sudo -n true failed" \
    sudo -n true

print_section "Zsh baseline"
zsh_config_dir="${ZDOTDIR:-$expected_zdotdir}"
expected_zshrc="${devcontainer_home}/zsh/.zshrc"
expected_p10k="${devcontainer_home}/zsh/.p10k.zsh"

if [[ -f "$oh_my_zsh_dir/oh-my-zsh.sh" ]]; then
    record_pass "Oh My Zsh" "installed (${oh_my_zsh_dir})"
else
    record_degraded "Oh My Zsh" "missing (${oh_my_zsh_dir}); plain Zsh fallback remains available"
fi

if [[ -f "$powerlevel10k_dir/powerlevel10k.zsh-theme" ]]; then
    record_pass "Powerlevel10k" "installed (${powerlevel10k_dir})"
else
    record_info "Powerlevel10k" "missing (${powerlevel10k_dir}); plain prompt fallback remains available"
fi

resolved_zshrc="$(readlink -f "$zsh_config_dir/.zshrc" 2>/dev/null || true)"
resolved_p10k="$(readlink -f "$zsh_config_dir/.p10k.zsh" 2>/dev/null || true)"

if [[ "$resolved_zshrc" == "$expected_zshrc" ]]; then
    record_pass "Zsh config link" "$zsh_config_dir/.zshrc"
else
    record_fail "Zsh config link" "expected ${expected_zshrc}, found ${resolved_zshrc:-missing}"
fi

if [[ "$resolved_p10k" == "$expected_p10k" ]]; then
    record_pass "Powerlevel10k config" "$zsh_config_dir/.p10k.zsh"
else
    record_fail "Powerlevel10k config" "expected ${expected_p10k}, found ${resolved_p10k:-missing}"
fi

if [[ -f "${devcontainer_home}/zsh/.zshrc" ]]; then
    while read -r plugin; do
        if [[ -z "$plugin" ]]; then
            continue
        fi

        if [[ -d "${oh_my_zsh_dir}/plugins/${plugin}" || -d "${oh_my_zsh_dir}/custom/plugins/${plugin}" ]]; then
            record_pass "Zsh plugin:${plugin}" "available"
        else
            record_info "Zsh plugin:${plugin}" "unavailable; startup must continue without it"
        fi
    done < <(sed -n '/desired_plugins=(/,/)/p' "${devcontainer_home}/zsh/.zshrc" | sed -e '1d' -e '$d' -e 's/#.*$//' | awk 'NF {print $1}')
fi

print_section "Developer integration"
git_config_global_file="${GIT_CONFIG_GLOBAL:-/home/vscode/.config/git/config}"
git_config_dir="$(dirname "$git_config_global_file")"
git_import_marker="$git_config_dir/.smartrural-host-imported"
git_import_suffix=""

if [[ -f "$git_import_marker" ]]; then
    git_import_suffix=" from host import"
fi

if git config --get user.name >/dev/null 2>&1 || git config --get user.email >/dev/null 2>&1; then
    record_info "Git identity" "configured${git_import_suffix}"
else
    record_info "Git identity" "not configured"
fi

gpg_format="$(git config --get gpg.format || true)"
commit_gpgsign="$(git config --get commit.gpgsign || true)"
tag_gpgsign="$(git config --get tag.gpgsign || true)"
user_signingkey="$(git config --get user.signingkey || true)"

commit_gpgsign="${commit_gpgsign,,}"
tag_gpgsign="${tag_gpgsign,,}"
gpg_format="${gpg_format,,}"

if [[ "$commit_gpgsign" == "true" || "$tag_gpgsign" == "true" ]]; then
    if [[ "${gpg_format:-openpgp}" == "ssh" ]]; then
        record_pass "Git signing" "SSH${git_import_suffix}"
    elif command_exists gpg; then
        record_pass "Git signing" "GPG/OpenPGP${git_import_suffix}"
    else
        record_degraded "Git signing" "OpenPGP configured but gpg is unavailable${git_import_suffix}"
    fi
elif [[ "$commit_gpgsign" == "false" || "$tag_gpgsign" == "false" || -n "$user_signingkey" || -n "$gpg_format" ]]; then
    record_info "Git signing" "disabled${git_import_suffix}"
else
    record_info "Git signing" "host config pending"
fi

gh_config_dir="${GH_CONFIG_DIR:-/home/vscode/.config/gh}"
dir_writable_status "GH config directory" "$gh_config_dir" required

gh_auth_marker="$gh_config_dir/.smartrural-host-auth-imported"
gh_auth_marker_state=""
if [[ -r "$gh_auth_marker" ]]; then
    gh_auth_marker_state="$(sed -n '1p' "$gh_auth_marker" 2>/dev/null || true)"
fi

if gh auth status --hostname github.com >/dev/null 2>&1 &&
    gh api user --hostname github.com --jq '.login' >/dev/null 2>&1; then
    case "$gh_auth_marker_state" in
        repaired-from-host-token)
            record_pass "GH auth" "authenticated via host token"
            ;;
        repaired-from-linux-keyring)
            record_pass "GH auth" "authenticated via Linux live keyring"
            ;;
        healthy-container-state)
            record_pass "GH auth" "authenticated; persistent container state preserved"
            ;;
        *)
            record_pass "GH auth" "authenticated"
            ;;
    esac
else
    case "$gh_auth_marker_state" in
        invalid-explicit-token)
            record_degraded "GH auth" "invalid explicit host token rejected"
            ;;
        config-imported-logged-out)
            record_degraded "GH auth" "logged out; non-secret GH config imported"
            ;;
        logged-out)
            record_degraded "GH auth" "logged out"
            ;;
        *)
            record_degraded "GH auth" "not authenticated"
            ;;
    esac
fi

if [[ -f "$gh_config_dir/config.yml" ]]; then
    record_info "GH config" "present in persistent container state"
else
    record_info "GH config" "not imported"
fi

agy_state_dir="${AGY_STATE_DIR:-${HOME:-/home/vscode}/.gemini}"
agy_import_dir="${SMART_RURAL_AGY_IMPORT_DIR:-/mnt/smartrural-import/agy}"
dir_writable_status "AGY config directory" "$agy_state_dir" required

if [[ -d "$agy_import_dir" ]] && dir_has_entries "$agy_import_dir"; then
    if [[ -f "$agy_state_dir/.smartrural-host-imported" ]]; then
        record_pass "AGY sync" "portable host configuration imported"
    else
        record_info "AGY sync" "host configuration available; container state preserved"
    fi
else
    record_info "AGY sync" "host configuration unavailable; container state preserved"
fi

if [[ -n "${GEMINI_API_KEY:-}" ]]; then
    record_pass "AGY auth" "GEMINI_API_KEY configured"
else
    record_degraded "AGY auth" "interactive keyring login required"
fi

codex_state_dir="${CODEX_HOME:-/home/vscode/.codex}"
codex_import_dir="${SMART_RURAL_CODEX_IMPORT_DIR:-/mnt/smartrural-import/codex}"
codex_import_marker="$codex_state_dir/.smartrural-host-imported"
codex_auth_file="$codex_state_dir/auth.json"
codex_link_dir="${SMART_RURAL_HOST_CODEX_LINK_DIR:-/mnt/smartrural-host-codex}"
codex_host_auth_file="$codex_link_dir/auth.json"
codex_source_available="no"

if [[ -d "$codex_import_dir" ]] && dir_has_entries "$codex_import_dir"; then
    codex_source_available="yes"
fi

codex_marker_state=""
if [[ -r "$codex_import_marker" ]]; then
    codex_marker_state="$(sed -n '1p' "$codex_import_marker" 2>/dev/null || true)"
fi
case "$codex_marker_state" in
    repaired-from-host)
        record_pass "Codex sync" "configuration imported from host"
        ;;
    "")
        if [[ "$codex_source_available" == "yes" ]]; then
            record_degraded "Codex sync" "host configuration available but not imported"
        else
            record_info "Codex sync" "host configuration unavailable"
        fi
        ;;
    *)
        record_info "Codex sync" "state present with marker ${codex_marker_state}"
        ;;
esac

# Never judge auth by a non-empty file: a forked copy stays non-empty after the
# host rotates its refresh token. Only the live host link is single-holder.
if [[ -L "$codex_auth_file" && "$(readlink -- "$codex_auth_file")" == "$codex_host_auth_file" ]]; then
    if [[ ! -s "$codex_host_auth_file" ]]; then
        record_degraded "Codex auth" "linked, but the host is logged out; codex login on the host or here"
    elif [[ ! -r "$codex_host_auth_file" || ! -w "$codex_host_auth_file" ]]; then
        record_degraded "Codex auth" "host credential is not readable and writable by $(id -un)"
    else
        record_pass "Codex auth" "linked to the live host credential"
    fi
elif [[ ! -d "$codex_link_dir" ]]; then
    if [[ -s "$codex_auth_file" ]]; then
        record_info "Codex auth" "container-local login; host credential link not mounted"
    else
        record_degraded "Codex auth" "logged out; host credential link not mounted"
    fi
else
    record_degraded "Codex auth" "not linked to the host credential; restart the container to relink"
fi

claude_config_dir="${CLAUDE_CONFIG_DIR:-/home/vscode/.claude}"
claude_credentials_file="$claude_config_dir/.credentials.json"
claude_host_link_dir="${SMART_RURAL_HOST_CLAUDE_LINK_DIR:-/mnt/smartrural-host-claude}"
claude_host_credentials_file="$claude_host_link_dir/.credentials.json"
if [[ -L "$claude_credentials_file" && "$(readlink -- "$claude_credentials_file")" == "$claude_host_credentials_file" ]]; then
    if [[ ! -r "$claude_host_credentials_file" || ! -w "$claude_host_credentials_file" ]]; then
        record_degraded "Claude Code auth" "host credential link is not readable and writable by $(id -un)"
    else
        record_pass "Claude Code auth" "linked to the live host credential file"
    fi
elif [[ -s "$claude_credentials_file" ]]; then
    record_info "Claude Code auth" "container-local credential; host file unavailable or not linked"
else
    record_degraded "Claude Code auth" "no credential file available; run claude to authenticate"
fi

if [[ -n "${SSH_AUTH_SOCK:-}" ]]; then
    record_pass "SSH_AUTH_SOCK" "$SSH_AUTH_SOCK"
else
    record_degraded "SSH_AUTH_SOCK" "unset"
fi

if command_exists ssh-add; then
    ssh_add_output="$(ssh-add -l 2>&1 || true)"
    case "$ssh_add_output" in
        *"The agent has no identities."*)
            record_degraded "SSH identities" "agent available, no identities"
            ;;
        *"Could not open a connection to your authentication agent."*|*"Error connecting to agent: No such file or directory"*)
            record_degraded "SSH identities" "agent unavailable"
            ;;
        "")
            record_degraded "SSH identities" "agent unavailable"
            ;;
        *)
            record_pass "SSH identities" "agent available"
            ;;
    esac
fi

dir_writable_status "Codex state directory" "$codex_state_dir" required
dir_writable_status "Claude Code state directory" "$claude_config_dir" required

print_section "Host integration"
staging_manifest=/mnt/smartrural-import/manifest.json
if [[ -r "$staging_manifest" ]]; then
    residual_staging_entries="$(find /mnt/smartrural-import -mindepth 1 -maxdepth 1 ! -name manifest.json -printf '%f\n' 2>/dev/null | LC_ALL=C sort)"
    if [[ -n "$residual_staging_entries" ]]; then
        record_fail "Host import staging" "ERROR payload remains: ${residual_staging_entries}"
    else
        record_pass "Host import staging" "consumed; manifest retained"
    fi
else
    record_degraded "Host import staging" "no fresh staging manifest"
fi
for item in \
    "Codex host state:${CODEX_HOME:-/home/vscode/.codex}/.smartrural-host-imported" \
    "GH host config:${gh_config_dir}/.smartrural-host-auth-imported" \
    "AGY portable config:${agy_state_dir}/.smartrural-host-imported"; do
    label="${item%%:*}"; marker="${item#*:}"
    if [[ -r "$marker" ]]; then record_pass "$label" "imported"; else record_degraded "$label" "unavailable"; fi
done
if [[ -r "${HOME:-/home/vscode}/.ssh/config" || -r "${HOME:-/home/vscode}/.ssh/known_hosts" ]]; then
    record_pass "SSH host config" "imported"
else
    record_degraded "SSH host config" "unavailable"
fi
record_info "AGY authentication" "portable configuration does not include host OS keyrings"

if docker info >/dev/null 2>&1; then
    record_pass "Docker daemon" "available"
    if docker ps >/dev/null 2>&1; then
        record_pass "Docker ps" "available"
    else
        record_degraded "Docker ps" "daemon available but docker ps failed"
    fi
else
    record_degraded "Docker daemon" "unavailable"
    record_degraded "Docker ps" "skipped because daemon is unavailable"
fi

# Docker config is per container: Dev Containers writes its per-window
# credential helper here and installs that helper only in this container.
docker_config_dir="${DOCKER_CONFIG:-/home/vscode/.docker}"
dir_writable_status "Docker config writable" "$docker_config_dir" required
docker_creds_store="$(jq -r '.credsStore // empty' "$docker_config_dir/config.json" 2>/dev/null || true)"
if [[ -z "$docker_creds_store" ]]; then
    record_info "Docker credential helper" "none configured"
elif command_exists "docker-credential-$docker_creds_store"; then
    record_pass "Docker credential helper" "docker-credential-$docker_creds_store"
else
    record_degraded "Docker credential helper" "docker-credential-$docker_creds_store is not on PATH; registry access fails"
fi

file_writable_status "Bash history" "${history_dir}/.bash_history" required
file_writable_status "Zsh history" "${history_dir}/.zsh_history" required

print_section "Persistent state"
dir_writable_status "History directory" "$history_dir" required
dir_writable_status "Codex writable" "${CODEX_HOME:-/home/vscode/.codex}" required
dir_writable_status "Claude Code writable" "${CLAUDE_CONFIG_DIR:-/home/vscode/.claude}" required
dir_writable_status "GH writable" "$gh_config_dir" required

print_section "Repository"
record_info "Workspace path" "$repo_root"

if git -C "$repo_root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    record_pass "Git repository" "yes"
else
    record_fail "Git repository" "workspace is not a Git repository"
fi

branch_name="$(git -C "$repo_root" branch --show-current 2>/dev/null || echo unavailable)"
record_info "Branch" "$branch_name"

# Informational only: a failing `git status` (for example a required clean
# filter that errors) must not abort the lifecycle under set -e/pipefail.
status_err="$(mktemp 2>/dev/null)" || status_err=/dev/null
if status_output="$(git -C "$repo_root" status --short 2>"$status_err")"; then
    status_summary="$(printf '%s' "$status_output" | grep -c '' || true)"
    record_info "Working tree changes" "${status_summary} path(s)"
else
    status_reason="$(head -n 1 "$status_err" || true)"
    record_info "Working tree changes" "unavailable${status_reason:+ ($status_reason)}"
fi
if [[ -f "$status_err" ]]; then rm -f "$status_err"; fi

# Volumes nested in the workspace need a host mount point that host-side
# installs can write; prepare-runtime-state.sh repairs root-owned ones.
host_workspace_dir="${SMART_RURAL_HOST_WORKSPACE_DIR:-/mnt/smartrural-host-workspace}"
workspace_mount_points=()
if [[ -n "${LOCAL_WORKSPACE_FOLDER:-}" && -d "$host_workspace_dir" ]]; then
    while IFS= read -r mount_target; do
        mount_target="$(printf '%b' "$mount_target")"
        if [[ "$mount_target" == "$LOCAL_WORKSPACE_FOLDER"/* ]]; then
            workspace_mount_points+=("${mount_target#"$LOCAL_WORKSPACE_FOLDER"/}")
        fi
    done < <(findmnt -rn -o TARGET 2>/dev/null || true)
fi
if [[ ! -d "$host_workspace_dir" ]]; then
    record_info "Host workspace view" "not mounted at $host_workspace_dir"
elif [[ "$(stat -c '%u' "$host_workspace_dir" 2>/dev/null || echo 0)" == 0 ]]; then
    # Some engines (Docker Desktop, rootless) can show host files as root here,
    # so root ownership says nothing about the host and the repair is skipped.
    record_info "Workspace mount points" "host ownership not visible; repair skipped"
elif ((${#workspace_mount_points[@]} == 0)); then
    record_info "Workspace mount points" "none nested in the workspace"
else
    for mount_point in "${workspace_mount_points[@]}"; do
        mount_point_uid="$(stat -c '%u' "$host_workspace_dir/$mount_point" 2>/dev/null || echo unknown)"
        if [[ "$mount_point_uid" == 0 ]]; then
            record_degraded "Host $mount_point" "root-owned on the host; host-side installs fail"
        else
            record_pass "Host $mount_point" "owned by uid $mount_point_uid on the host"
        fi
    done
fi

record_info "Project validation" "run bash .devcontainer/scripts/validate.sh runtime for project checks"

print_section "Summary"
record_info "PASS count" "${pass_count}"
record_info "DEGRADED count" "${degraded_count}"
record_info "INFO count" "${info_count}"

if ((required_failures > 0)); then
    record_fail "Summary" "${required_failures} required feature(s) failed"
    exit 1
fi

record_pass "Summary" "0 required failures"
