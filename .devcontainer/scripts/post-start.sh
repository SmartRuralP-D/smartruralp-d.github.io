#!/usr/bin/env bash

set -euo pipefail

repo_root=/workspace
if [[ ! -d "$repo_root" ]]; then
    repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fi
cd "$repo_root"

configured_shell="${DEVCONTAINER_SHELL:-bash}"
if [[ -z "$configured_shell" ]]; then
    configured_shell="bash"
fi

case "$configured_shell" in
    bash)
        configured_shell_path="/bin/bash"
        ;;
    zsh)
        configured_shell_path="/usr/bin/zsh"
        ;;
    *)
        printf 'Unsupported DEVCONTAINER_SHELL: %s\n' "$configured_shell" >&2
        printf 'Supported values are: bash, zsh. Empty or absent defaults to bash.\n' >&2
        exit 1
        ;;
esac

if [[ ! -x "$configured_shell_path" ]]; then
    printf 'Configured shell executable is not available: %s\n' "$configured_shell_path" >&2
    exit 1
fi

bash .devcontainer/scripts/prepare-container.sh

current_shell="$(getent passwd vscode | awk -F: '{print $7}')"
if [[ "$current_shell" != "$configured_shell_path" ]]; then
    if command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
        sudo usermod --shell "$configured_shell_path" vscode
    else
        printf 'Cannot set vscode login shell to %s: sudo is unavailable.\n' "$configured_shell_path" >&2
        exit 1
    fi
fi

source .devcontainer/scripts/use-node.sh
bash .devcontainer/scripts/ensure-project-state.sh
printf 'SmartRural landing-page Dev Container post-start completed successfully (%s).\n' "$configured_shell"
