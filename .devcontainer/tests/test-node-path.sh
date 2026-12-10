#!/usr/bin/env bash

# Runs inside the Dev Container. Every process, including a raw `docker exec`
# that skips the login shell and the Dev Containers CLI env probe, must resolve
# Node/npm from .nvmrc instead of the system Node the claude-code Feature installs.

set -euo pipefail

if [[ ! -e /.dockerenv || ! -r /workspace/.nvmrc ]]; then
    printf 'SKIP node-path test: run it inside the Dev Container\n'
    exit 0
fi

expected_node="v$(tr -d '[:space:]' < /workspace/.nvmrc)"
# shellcheck source=../tool-versions.sh disable=SC1091
source "$(dirname "${BASH_SOURCE[0]}")/../tool-versions.sh"

fail() {
    printf 'FAIL %s\n' "$1" >&2
    exit 1
}

# This shell may already have nvm activated (validate-project.sh sources
# use-node.sh), so its PATH proves nothing. Take PATH from the container's own
# process environment, which is what a raw `docker exec` starts from.
container_path="$(sudo -n cat /proc/1/environ | tr '\0' '\n' | sed -n 's/^PATH=//p')"
[[ -n "$container_path" ]] || fail 'could not read the container PATH from /proc/1/environ'
case "$container_path" in
    /home/vscode/.nvm/current/bin:*) ;;
    *) fail "container PATH does not start with /home/vscode/.nvm/current/bin: $container_path" ;;
esac

# Non-login lookups with the container's own PATH and a stripped environment.
test "$(env -i PATH="$container_path" node --version)" = "$expected_node" || fail "env -i node is not $expected_node"
test "$(env -i PATH="$container_path" sh -c 'node --version')" = "$expected_node" || fail "sh -c node is not $expected_node"
test "$(env -i PATH="$container_path" npm --version)" = "$DEVCONTAINER_NPM_VERSION" || fail "npm is not $DEVCONTAINER_NPM_VERSION"

for tool in node npm npx corepack; do
    resolved="$(env -i PATH="$container_path" sh -c "command -v $tool")"
    case "$resolved" in
        /home/vscode/.nvm/*) ;;
        *) fail "$tool resolves to $resolved, not the nvm install" ;;
    esac
done

# The stable symlink the container PATH points at must track the .nvmrc version.
test "$("$NVM_DIR/current/bin/node" --version)" = "$expected_node" || fail 'NVM_DIR/current does not point at the .nvmrc version'

# The Feature-installed CLIs must keep working, and claude must run on the nvm Node.
for tool in claude codex agy; do
    env -i PATH="$container_path" sh -c "command -v $tool" >/dev/null || fail "$tool is not on the container PATH"
done
env -i PATH="$container_path" claude --version >/dev/null || fail 'claude --version failed'

printf 'PASS Node %s and npm %s resolve in non-login shells; claude still resolves\n' "$expected_node" "$DEVCONTAINER_NPM_VERSION"
