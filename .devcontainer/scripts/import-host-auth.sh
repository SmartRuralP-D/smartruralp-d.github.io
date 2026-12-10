#!/usr/bin/env bash

set -euo pipefail

staging_root="${SMART_RURAL_HOST_IMPORT_STAGING_DIR:-/mnt/smartrural-import}"

cleanup_transient_gh_token() {
    rm -f \
        "$staging_root/gh/token" \
        "$staging_root/gh-token"
}

trap cleanup_transient_gh_token EXIT

has_entries() {
    local dir="$1"

    find "$dir" -mindepth 1 -maxdepth 1 -print -quit | grep -q .
}

assert_staging_consumed() {
    local unexpected

    unexpected="$(find "$staging_root" -mindepth 1 -maxdepth 1 ! -name manifest.json -printf '%f\n' 2>/dev/null | LC_ALL=C sort)"
    if [[ -n "$unexpected" ]]; then
        printf 'ERROR unexpected sensitive staging entries remain: %s\n' "$unexpected" >&2
        return 1
    fi
}

consume_host_import_staging() {
    # A missing manifest means no complete generation was supplied. Preserve
    # that state for retry/diagnosis; only a successful, complete import is
    # destructive.
    [[ -f "$staging_root/manifest.json" ]] || return 0
    find "$staging_root" -mindepth 1 -maxdepth 1 ! -name manifest.json -exec rm -rf -- {} +
    assert_staging_consumed
}

has_recursive_entries() {
    local dir="$1"

    find "$dir" -mindepth 1 -print -quit | grep -q .
}

build_rsync_excludes_for_broken_symlinks() {
    local source_dir="$1"
    local exclude_file="$2"

    : >"$exclude_file"

    (
        cd "$source_dir"
        find . -xtype l -print
    ) | sed 's#^\./##' | grep -v '^$' >"$exclude_file" || true
}

rsync_dereferenced_tree() {
    local source_dir="$1"
    local target_dir="$2"
    local exclude_file

    exclude_file="$(mktemp)"
    build_rsync_excludes_for_broken_symlinks "$source_dir" "$exclude_file"

    if [[ -s "$exclude_file" ]]; then
        rsync -aL --no-owner --no-group --exclude-from="$exclude_file" -- "$source_dir"/ "$target_dir"/
    else
        rsync -aL --no-owner --no-group -- "$source_dir"/ "$target_dir"/
    fi

    rm -f "$exclude_file"
}

rsync_selected_codex_state() {
    local source_dir="$1"
    local target_dir="$2"

    rsync -aL --no-owner --no-group \
        --include='*/' \
        --include='config.toml' \
        --include='installation_id' \
        --include='version.json' \
        --include='.codex-global-state.json' \
        --include='.personality_migration' \
        --include='AGENTS.md' \
        --include='rules/***' \
        --include='memories/***' \
        --exclude='*' \
        -- "$source_dir"/ "$target_dir"/
}

has_selected_codex_state() {
    local source_dir="$1"
    local candidate

    for candidate in \
        config.toml \
        installation_id \
        version.json \
        .codex-global-state.json \
        .personality_migration \
        AGENTS.md
    do
        if [[ -s "$source_dir/$candidate" ]]; then
            return 0
        fi
    done

    for candidate in rules memories; do
        if [[ -d "$source_dir/$candidate" ]] && has_recursive_entries "$source_dir/$candidate"; then
            return 0
        fi
    done

    return 1
}

agy_selected_paths=(
    antigravity-cli/settings.json
    antigravity-cli/keybindings.json
    antigravity-cli/plugins
    antigravity-cli/skills
    antigravity-cli/rules
    config/mcp_config.json
    GEMINI.md
)

has_selected_agy_state() {
    local source_dir="$1"
    local relative_path

    for relative_path in "${agy_selected_paths[@]}"; do
        if [[ -f "$source_dir/$relative_path" ]] && [[ -s "$source_dir/$relative_path" ]] ||
            [[ -d "$source_dir/$relative_path" ]] && has_recursive_entries "$source_dir/$relative_path"; then
            return 0
        fi
    done

    return 1
}

write_marker() {
    local marker="$1"
    local state="$2"

    install -d -m 0755 "$(dirname "$marker")"
    printf '%s\n' "$state" >"$marker"
}

sync_codex_file_from_host() {
    local source_dir="$1"
    local target_dir="$2"
    local relative_path="$3"
    local source_file="$source_dir/$relative_path"
    local target_file="$target_dir/$relative_path"

    if [[ ! -s "$source_file" ]]; then
        return 1
    fi

    install -d -m 0755 "$(dirname "$target_file")"
    if [[ ! -e "$target_file" ]] || ! cmp -s "$source_file" "$target_file"; then
        cp -fL "$source_file" "$target_file"
    fi

    return 0
}

sync_codex_dir_from_host() {
    local source_dir="$1"
    local target_dir="$2"
    local relative_path="$3"
    local source_path="$source_dir/$relative_path"
    local target_path="$target_dir/$relative_path"

    if [[ ! -d "$source_path" ]]; then
        return 1
    fi

    install -d -m 0755 "$target_path"
    rsync -aL --delete --no-owner --no-group -- "$source_path"/ "$target_path"/
    return 0
}

sync_codex_state_from_host() {
    local source_dir="$1"
    local target_dir="$2"
    local synced=1
    local path

    for path in \
        config.toml \
        installation_id \
        version.json \
        .codex-global-state.json \
        .personality_migration \
        AGENTS.md
    do
        if sync_codex_file_from_host "$source_dir" "$target_dir" "$path"; then
            synced=0
        fi
    done

    for path in rules memories; do
        if sync_codex_dir_from_host "$source_dir" "$target_dir" "$path"; then
            synced=0
        fi
    done

    return "$synced"
}

sync_agy_state_from_host() {
    local source_dir="$1"
    local target_dir="$2"
    local relative_path
    local source_path
    local target_path

    for relative_path in "${agy_selected_paths[@]}"; do
        source_path="$source_dir/$relative_path"
        target_path="$target_dir/$relative_path"

        if [[ -f "$source_path" ]] && [[ -s "$source_path" ]]; then
            install -d -m 0755 "$(dirname "$target_path")"
            cp -fL "$source_path" "$target_path"
        elif [[ -d "$source_path" ]]; then
            install -d -m 0755 "$target_path"
            rsync -aL --delete --no-owner --no-group -- "$source_path"/ "$target_path"/
        fi
    done
}

import_agy_state() {
    local source_dir="$1"
    local target_dir="$2"
    local marker_file="$3"

    install -d -m 0755 "$target_dir"

    if [[ -d "$source_dir" ]] && has_entries "$source_dir" && has_selected_agy_state "$source_dir"; then
        sync_agy_state_from_host "$source_dir" "$target_dir"
        write_marker "$marker_file" "repaired-from-host"
        printf 'INFO AGY configuration imported from %s into %s\n' "$source_dir" "$target_dir"
        return 0
    fi

    if [[ ! -d "$source_dir" ]] || ! has_entries "$source_dir"; then
        printf 'INFO AGY import skipped: no host source available (%s)\n' "$source_dir"
        return 0
    fi

    if ! has_selected_agy_state "$source_dir"; then
        printf 'INFO AGY import skipped: no eligible host source available (%s)\n' "$source_dir"
    fi
}

gh_auth_healthy() {
    local target_dir="$1"
    local login

    env -u GH_TOKEN -u GITHUB_TOKEN GH_CONFIG_DIR="$target_dir" \
        gh auth status --hostname github.com >/dev/null 2>&1 || return 1
    login="$(env -u GH_TOKEN -u GITHUB_TOKEN GH_CONFIG_DIR="$target_dir" \
        gh api user --hostname github.com --jq '.login' 2>/dev/null || true)"
    [[ -n "$login" ]]
}

import_codex_state() {
    local source_dir="$1"
    local target_dir="$2"
    local marker_file="$3"
    local source_available=0

    install -d -m 0755 "$target_dir"

    if [[ -d "$source_dir" ]] && has_entries "$source_dir" && has_selected_codex_state "$source_dir"; then
        source_available=1
    fi

    if (( source_available )); then
        sync_codex_state_from_host "$source_dir" "$target_dir"
        write_marker "$marker_file" "repaired-from-host"
        printf 'INFO Codex configuration imported from %s into %s\n' "$source_dir" "$target_dir"
        return 0
    fi

    if [[ ! -d "$source_dir" ]] || ! has_entries "$source_dir"; then
        printf 'INFO Codex import skipped: no host source available (%s)\n' "$source_dir"
        return 0
    fi

    if ! has_selected_codex_state "$source_dir"; then
        printf 'INFO Codex import skipped: no eligible host source available (%s)\n' "$source_dir"
        return 0
    fi
}

# Codex rotates its ChatGPT refresh token on every refresh, so two copies of
# auth.json are two holders of one single-use token: whichever side refreshes
# second is rejected with invalid_refresh_token and stays logged out. The
# container therefore never keeps its own copy. auth.json is a symlink to the
# live host file, which Codex rewrites in place, so both share one token.
link_host_codex_auth() {
    local target_dir="$1"
    local link_dir="$2"
    local marker_file="$3"
    local target="$target_dir/auth.json"
    local host_auth="$link_dir/auth.json"
    local replaced="$target_dir/auth.json.replaced-by-host-link"

    install -d -m 0755 "$target_dir"

    if [[ ! -d "$link_dir" ]]; then
        rm -f -- "$marker_file"
        printf 'INFO Codex host credential link unavailable: %s is not mounted; container auth stays local\n' "$link_dir"
        return 0
    fi

    if [[ ! -L "$target" || "$(readlink -- "$target")" != "$host_auth" ]]; then
        if [[ -L "$target" ]]; then
            rm -f -- "$target"
        elif [[ -e "$target" ]]; then
            if [[ -s "$target" && ! -s "$host_auth" && -w "$link_dir" ]]; then
                # Move rather than copy, so the login still has one holder.
                install -m 0600 -- "$target" "$host_auth"
                rm -f -- "$target"
                printf 'INFO Codex container login moved to the host credential (%s)\n' "$host_auth"
            else
                mv -f -- "$target" "$replaced"
                chmod 0600 "$replaced"
                printf 'INFO Codex container-local auth replaced by the host credential link (previous file: %s)\n' "$replaced"
            fi
        fi
        ln -s -- "$host_auth" "$target"
    fi

    if [[ -s "$host_auth" ]]; then
        write_marker "$marker_file" "linked-to-host"
        printf 'INFO Codex auth linked to the live host credential (%s)\n' "$host_auth"
    else
        write_marker "$marker_file" "linked-host-logged-out"
        printf 'INFO Codex auth linked to the host credential path, but the host is logged out; codex login on the host or here signs in both\n'
    fi
}

# Claude Code writes its file-backed login to .credentials.json. Keep its
# refreshable credential single-holder by linking the persistent config to the
# writable host mount. macOS Keychain logins do not expose this file, so the
# container keeps its own credential when the host file is absent.
link_host_claude_credentials() {
    local target_dir="$1"
    local link_dir="$2"
    local target="$target_dir/.credentials.json"
    local host_credentials="$link_dir/.credentials.json"
    local replaced="$target_dir/.credentials.json.replaced-by-host-link"

    install -d -m 0700 "$target_dir"

    if [[ ! -d "$link_dir" || ! -f "$host_credentials" ]]; then
        rm -f -- "$target_dir/.smartrural-host-auth-link"
        printf 'INFO Claude Code host credential unavailable: using container-local login when present\n'
        return 0
    fi

    if [[ ! -L "$target" || "$(readlink -- "$target")" != "$host_credentials" ]]; then
        if [[ -L "$target" ]]; then
            rm -f -- "$target"
        elif [[ -e "$target" ]]; then
            mv -f -- "$target" "$replaced"
            chmod 0600 "$replaced"
            printf 'INFO Claude Code container credential preserved before linking host credentials\n'
        fi
        ln -s -- "$host_credentials" "$target"
    fi

    write_marker "$target_dir/.smartrural-host-auth-link" "linked-to-host"
    printf 'INFO Claude Code credentials linked to the live host file\n'
}

seed_gh_config_from_host() {
    local source_dir="$1"
    local target_dir="$2"

    if [[ ! -d "$source_dir" ]] || ! has_entries "$source_dir"; then
        return 1
    fi

    install -d -m 0755 "$target_dir"
    if [[ -s "$source_dir/config.yml" ]]; then
        cp -fL "$source_dir/config.yml" "$target_dir/config.yml"
        return 0
    fi
    return 1
}

git_config_value_from_file() {
    local source_file="$1"
    local key="$2"

    if [[ ! -r "$source_file" ]]; then
        return 1
    fi

    git config -f "$source_file" --get "$key" 2>/dev/null || return 1
}

git_config_value_from_global() {
    local key="$1"

    git config --global --get "$key" 2>/dev/null || return 1
}

import_git_identity() {
    local source_file="$1"
    local target_file="$2"
    local marker_file="$3"
    local imported_keys=()
    local target_dir
    local key
    local current_value
    local host_value

    if [[ ! -r "$source_file" ]]; then
        printf 'INFO Git identity import skipped: no host source available (%s)\n' "$source_file"
        return 0
    fi

    target_dir="$(dirname "$target_file")"
    install -d -m 0755 "$target_dir"

    for key in user.name user.email user.signingkey commit.gpgsign tag.gpgsign gpg.format pull.rebase; do
        current_value="$(git_config_value_from_global "$key" || true)"
        if [[ -n "$current_value" ]]; then
            continue
        fi

        host_value="$(git_config_value_from_file "$source_file" "$key" || true)"
        if [[ -z "$host_value" ]]; then
            continue
        fi

        git config --global "$key" "$host_value"
        imported_keys+=("$key")
    done

    if ((${#imported_keys[@]} > 0)); then
        printf '%s\n' "${imported_keys[@]}" > "$marker_file"
        printf 'INFO Git identity imported from host into %s\n' "$target_file"
        return 0
    fi

    printf 'INFO Git identity preserved: container Git configuration is already populated (%s)\n' "$target_file"
}

repair_gh_from_host_token() {
    local target_dir="$1"
    local token_file="$2"
    local token=""

    if [[ ! -r "$token_file" ]]; then
        printf 'INFO GH auth bootstrap skipped: host token file unavailable (%s)\n' "$token_file"
        return 1
    fi

    token="$(tr -d '\r\n' <"$token_file")"
    if [[ -z "$token" ]]; then
        printf 'INFO GH auth bootstrap skipped: host token file empty (%s)\n' "$token_file"
        return 1
    fi

    if printf '%s' "$token" | env -u GH_TOKEN -u GITHUB_TOKEN GH_CONFIG_DIR="$target_dir" \
        gh auth login --hostname github.com --git-protocol https --with-token >/dev/null 2>&1; then
        if gh_auth_healthy "$target_dir"; then
            return 0
        fi
        printf 'ERROR GH auth bootstrap failed: imported host token did not produce usable authentication in %s\n' "$target_dir" >&2
        return 2
    fi

    printf 'ERROR GH auth bootstrap failed: host token could not be imported into %s\n' "$target_dir" >&2
    return 2
}

repair_gh_auth() {
    local source_dir="$1"
    local target_dir="$2"
    local marker_file="$3"
    local token_file="$4"
    local token_source="${SMART_RURAL_GH_AUTH_SOURCE:-unknown}"
    local config_imported=0

    install -d -m 0755 "$target_dir"

    # An explicit host token always wins. Validate it before looking at the
    # persistent target, and never fall back to keyring/config state if it is
    # invalid.
    if [[ -s "$token_file" ]]; then
        rm -f "$target_dir/hosts.yml" "$marker_file"
        if repair_gh_from_host_token "$target_dir" "$token_file"; then
            if [[ "$token_source" == linux-keyring ]]; then
                write_marker "$marker_file" "repaired-from-linux-keyring"
                printf 'INFO GH auth repaired from Linux live keyring into %s\n' "$target_dir"
            else
                write_marker "$marker_file" "repaired-from-host-token"
                printf 'INFO GH auth repaired from host token into %s\n' "$target_dir"
            fi
            return 0
        fi
        rm -f "$target_dir/hosts.yml" "$marker_file"
        write_marker "$marker_file" "invalid-explicit-token"
        printf 'ERROR GH auth rejected: explicit host credential is not usable; keyring fallback was not attempted\n' >&2
        # Local divergence from upstream: a rejected explicit token leaves GH
        # logged out (DEGRADED, see doctor.sh) but must not abort the rest of
        # the import or container creation. initializeCommand re-stages the
        # token on every launch, so failing here would break every start.
        return 0
    fi

    if gh_auth_healthy "$target_dir"; then
        write_marker "$marker_file" "healthy-container-state"
        printf 'INFO GH auth preserved: container auth is already healthy (%s)\n' "$target_dir"
        return 0
    fi

    if [[ ! -d "$source_dir" ]] || ! has_entries "$source_dir"; then
        printf 'INFO GH CLI config import skipped: no host source available (%s)\n' "$source_dir"
    elif seed_gh_config_from_host "$source_dir" "$target_dir"; then
        config_imported=1
        printf 'INFO GH CLI config imported without credentials into %s\n' "$target_dir"
    else
        printf 'INFO GH CLI config import skipped: no eligible non-secret config available (%s)\n' "$source_dir"
    fi

    # hosts.yml alone is never authentication. Remove stale auth/config state
    # when no validated portable source was staged, while preserving harmless
    # config.yml settings for the next interactive login.
    rm -f "$target_dir/hosts.yml"
    if (( config_imported )); then
        write_marker "$marker_file" "config-imported-logged-out"
        printf 'INFO GH authentication: DEGRADED / logged out (config imported; no usable credential source)\n'
    else
        write_marker "$marker_file" "logged-out"
        printf 'INFO GH authentication: DEGRADED / logged out\n'
    fi
    return 0
}

git_import_dir="${SMART_RURAL_GIT_IMPORT_DIR:-/mnt/smartrural-import/git}"
git_import_file="${git_import_dir}/config"
git_config_file="${GIT_CONFIG_GLOBAL:-/home/vscode/.config/git/config}"

import_git_identity \
    "$git_import_file" \
    "$git_config_file" \
    "$(dirname "$git_config_file")/.smartrural-host-imported"

# Preserve an imported or container-owned pull.rebase choice; otherwise use
# the repository's merge default so divergent pulls have an explicit policy.
if ! git config --global --get pull.rebase >/dev/null 2>&1; then
    git config --global pull.rebase false
fi

codex_import_dir="${SMART_RURAL_CODEX_IMPORT_DIR:-/mnt/smartrural-import/codex}"
agy_import_dir="${SMART_RURAL_AGY_IMPORT_DIR:-/mnt/smartrural-import/agy}"
agy_state_dir="${AGY_STATE_DIR:-${HOME:-/home/vscode}/.gemini}"
gh_import_dir="${SMART_RURAL_GH_IMPORT_DIR:-/mnt/smartrural-import/gh}"
gh_token_import_file="${SMART_RURAL_GH_TOKEN_IMPORT_FILE:-/mnt/smartrural-import/gh/token}"

if [[ -r "$staging_root/manifest.json" ]] && command -v jq >/dev/null 2>&1; then
    SMART_RURAL_GH_AUTH_SOURCE="$(jq -r '.sources.ghAuth // "unknown"' "$staging_root/manifest.json" 2>/dev/null || printf '%s' unknown)"
    export SMART_RURAL_GH_AUTH_SOURCE
fi

import_codex_state \
    "$codex_import_dir" \
    "${CODEX_HOME:-/home/vscode/.codex}" \
    "${CODEX_HOME:-/home/vscode/.codex}/.smartrural-host-imported"

link_host_codex_auth \
    "${CODEX_HOME:-/home/vscode/.codex}" \
    "${SMART_RURAL_HOST_CODEX_LINK_DIR:-/mnt/smartrural-host-codex}" \
    "${CODEX_HOME:-/home/vscode/.codex}/.smartrural-host-auth-link"

link_host_claude_credentials \
    "${CLAUDE_CONFIG_DIR:-/home/vscode/.claude}" \
    "${SMART_RURAL_HOST_CLAUDE_LINK_DIR:-/mnt/smartrural-host-claude}"

import_agy_state \
    "$agy_import_dir" \
    "$agy_state_dir" \
    "$agy_state_dir/.smartrural-host-imported"

repair_gh_auth \
    "$gh_import_dir" \
    "${GH_CONFIG_DIR:-/home/vscode/.config/gh}" \
    "${GH_CONFIG_DIR:-/home/vscode/.config/gh}/.smartrural-host-auth-imported" \
    "$gh_token_import_file"

ssh_import_dir="${SMART_RURAL_SSH_IMPORT_DIR:-/mnt/smartrural-import/ssh}"
ssh_target_dir="${HOME:-/home/vscode}/.ssh"
install -d -m 0700 "$ssh_target_dir"
for ssh_file in config known_hosts known_hosts.old; do
    if [[ -s "$ssh_import_dir/$ssh_file" ]]; then
        cp -fL -- "$ssh_import_dir/$ssh_file" "$ssh_target_dir/$ssh_file"
        chmod 600 "$ssh_target_dir/$ssh_file"
    fi
done

# Successful imports consume sensitive staging. Keep only the non-secret manifest
# for diagnostics; on an importer failure set -e preserves evidence for repair.
consume_host_import_staging
