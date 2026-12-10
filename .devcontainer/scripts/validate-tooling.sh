#!/usr/bin/env bash

# Checks the tools and state directories this Dev Container image provides.
# Project checks live in validate-project.sh.
set -euo pipefail

required_commands=(bash zsh git gh codex claude agy docker curl jq ping rsync shellcheck tmux node npm)
for command_name in "${required_commands[@]}"; do
    command -v "$command_name" >/dev/null 2>&1 || {
        printf 'Missing Dev Container command: %s\n' "$command_name" >&2
        exit 1
    }
done

bash -lc 'test -n "$PATH"'
zsh -lc 'test -n "$PATH"'

for state_dir in \
    /commandhistory \
    "${CODEX_HOME:-/home/vscode/.codex}" \
    "${CLAUDE_CONFIG_DIR:-/home/vscode/.claude}" \
    /home/vscode/.gemini \
    "${GH_CONFIG_DIR:-/home/vscode/.config/gh}" \
    "${DOCKER_CONFIG:-/home/vscode/.docker}"
do
    test -d "$state_dir"
    test -w "$state_dir"
done

printf 'Dev Container tooling is available (bash and zsh).\n'
