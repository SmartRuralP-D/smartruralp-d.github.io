#!/usr/bin/env bash

# Prepare named-volume backed state before any consumer or diagnostic code runs.
# This is deliberately safe to call from both postCreate and postStart.
set -euo pipefail

state_dirs=(
    /commandhistory
    /home/vscode/.codex
    /home/vscode/.claude
    /home/vscode/.gemini
    /home/vscode/.config/gh
    /home/vscode/.config/git
    /home/vscode/.docker
    /home/vscode/.ssh
)

repair_dir() {
    local dir="$1" probe
    probe="$dir/.devcontainer-write-check"
    mkdir -p "$dir"
    if ! touch "$probe" 2>/dev/null; then
        sudo -n chown -R vscode:vscode "$dir"
        touch "$probe"
    fi
    rm -f "$probe"
    chmod u+rwx "$dir"
}

for state_dir in "${state_dirs[@]}"; do repair_dir "$state_dir"; done

# On Linux engines, the host-import helper's create_host_path makes a missing
# host ~/.codex as root. Hand only that top-level directory to the remote user,
# whose UID matches the host user; never recurse into the host's Codex state.
host_codex_link_dir="${SMART_RURAL_HOST_CODEX_LINK_DIR:-/mnt/smartrural-host-codex}"
if [[ -d "$host_codex_link_dir" && ! -w "$host_codex_link_dir" && "$(stat -c '%u' "$host_codex_link_dir")" == 0 ]]; then
    sudo -n chown vscode:vscode "$host_codex_link_dir"
    chmod 0700 "$host_codex_link_dir"
fi
# On Linux engines, the host-import helper's create_host_path makes a missing
# host ~/.claude as root, as it does for ~/.codex. Repair only the mount root;
# credential ownership and contents remain controlled by the host user.
host_claude_link_dir="${SMART_RURAL_HOST_CLAUDE_LINK_DIR:-/mnt/smartrural-host-claude}"
if [[ -d "$host_claude_link_dir" && ! -w "$host_claude_link_dir" && "$(stat -c '%u' "$host_claude_link_dir")" == 0 ]]; then
    sudo -n chown vscode:vscode "$host_claude_link_dir"
    chmod 0700 "$host_claude_link_dir"
fi
# Consumers mount named volumes inside the workspace (node_modules, .venv). A
# rootful engine creates each missing host mount point as root, so host-side
# installs fail. Through the host workspace view, hand only empty, root-owned
# mount points to the workspace owner, never recursing. Unlike the repairs
# above this only helps the host, so a failure warns instead of failing start.
repair_workspace_mount_points() {
    local workspace="${LOCAL_WORKSPACE_FOLDER:-}"
    local host_view="${SMART_RURAL_HOST_WORKSPACE_DIR:-/mnt/smartrural-host-workspace}"
    local owner target relative host_dir first_entry

    [[ -n "$workspace" && -d "$host_view" ]] || return 0
    owner="$(stat -c '%u:%g' "$host_view")"
    [[ -n "$owner" && "${owner%%:*}" != 0 ]] || return 0

    while IFS= read -r target; do
        target="$(printf '%b' "$target")"
        [[ "$target" == "$workspace"/* ]] || continue
        relative="${target#"$workspace"/}"
        host_dir="$host_view/$relative"
        [[ -d "$host_dir" && ! -L "$host_dir" && "$(realpath -e "$host_dir")" == "$host_view/$relative" \
            && "$(stat -c '%u' "$host_dir")" == 0 ]] || continue
        # An unreadable directory must not pass as empty.
        first_entry="$(find "$host_dir" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" || continue
        [[ -z "$first_entry" ]] || continue
        sudo -n chown "$owner" "$host_dir" \
            || printf 'Cannot hand host mount point %s to %s.\n' "$relative" "$owner" >&2
    done < <(findmnt -rn -o TARGET)
}
repair_workspace_mount_points || printf 'Skipped repairing host workspace mount points.\n' >&2
touch /commandhistory/.bash_history /commandhistory/.zsh_history
sudo -n chown vscode:vscode /commandhistory/.bash_history /commandhistory/.zsh_history
chmod 700 /home/vscode/.ssh
