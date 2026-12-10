#!/usr/bin/env bash

set -euo pipefail

node_modules_dir="${SMART_RURAL_LANDING_NODE_MODULES_DIR:-/workspace/node_modules}"
npm_cache_dir="${SMART_RURAL_LANDING_NPM_CACHE_DIR:-/home/vscode/.npm}"

ensure_sudo() {
    if ! command -v sudo >/dev/null 2>&1 || ! sudo -n true >/dev/null 2>&1; then
        printf 'Cannot repair landing-page Dev Container state: sudo is unavailable.\n' >&2
        exit 1
    fi
}

probe_writable_dir() {
    local dir="$1"
    local probe="$dir/.devcontainer-write-check.$$"

    if touch "$probe" 2>/dev/null; then
        rm -f "$probe"
        return 0
    fi
    return 1
}

# Early-exit walk: prints the first entry not owned by vscode, if any. It stays
# on one filesystem and does not follow symlinks.
has_foreign_owned_entry() {
    local dir="$1"

    [[ -n "$(find "$dir" -xdev ! -user vscode -print -quit 2>/dev/null || true)" ]]
}

repair_dir() {
    local dir="$1"

    mkdir -p "$dir"
    if probe_writable_dir "$dir" && ! has_foreign_owned_entry "$dir"; then
        return 0
    fi

    ensure_sudo
    if ! probe_writable_dir "$dir"; then
        if sudo chown vscode:vscode "$dir" && probe_writable_dir "$dir" && ! has_foreign_owned_entry "$dir"; then
            printf 'Repaired landing-page state directory ownership: %s\n' "$dir"
            return 0
        fi
    fi
    # -xdev stays on one filesystem; find never follows symlinks and chown -h
    # changes the link itself, so nothing outside the directory is touched.
    if sudo find "$dir" -xdev ! -user vscode -exec chown -h vscode:vscode {} + \
        && probe_writable_dir "$dir" && ! has_foreign_owned_entry "$dir"; then
        printf 'Recursively repaired landing-page state directory ownership: %s\n' "$dir"
        return 0
    fi

    printf 'Landing-page state directory is not writable by vscode: %s\n' "$dir" >&2
    exit 1
}

repair_dir "$node_modules_dir"
repair_dir "$npm_cache_dir"
printf 'SmartRural landing-page state is ready.\n'
