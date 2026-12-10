#!/usr/bin/env bash

set -euo pipefail

repo_root="$(git rev-parse --show-toplevel)"
cd "$repo_root"

test -s .nvmrc
grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' .nvmrc

shell_files=(
    .devcontainer/scripts/*.sh
    .devcontainer/tests/*.sh
    .devcontainer/tool-versions.sh
)
for shell_file in "${shell_files[@]}"; do
    bash -n "$shell_file"
done
zsh -n .devcontainer/scripts/profile-nvm.zsh
zsh -n .devcontainer/zsh/.zshrc
zsh -n .devcontainer/zsh/.p10k.zsh

required_assets=(
    .devcontainer/Dockerfile
    .devcontainer/devcontainer.json
    .devcontainer/devcontainer-lock.json
    .devcontainer/host-import.compose.yml
    .devcontainer/.env.example
    .devcontainer/zsh/.zshrc
    .devcontainer/zsh/.p10k.zsh
    .devcontainer/scripts/prepare-container.sh
    .devcontainer/scripts/prepare-runtime-state.sh
    .devcontainer/scripts/configure-workspace-git.sh
    .devcontainer/scripts/stage-host-import.sh
    .devcontainer/scripts/import-host-auth.sh
    .devcontainer/scripts/read-host-gh-keyring.sh
    .devcontainer/scripts/install-zsh-baseline.sh
    .devcontainer/scripts/doctor.sh
    .devcontainer/scripts/validate-tooling.sh
)
required_assets+=(.dockerignore)
for asset in "${required_assets[@]}"; do
    test -s "$asset" || { printf 'Missing Dev Container asset: %s\n' "$asset" >&2; exit 1; }
done

if grep -nE 'nvm[[:space:]]+install' .devcontainer/scripts/use-node.sh .devcontainer/scripts/post-create.sh .devcontainer/scripts/post-start.sh; then
    printf 'Runtime lifecycle must not install Node with nvm.\n' >&2
    exit 1
fi

if grep -rnE 'base-devcontainer:|BASE_IMAGE' .devcontainer/Dockerfile .devcontainer/devcontainer.json .devcontainer/host-import.compose.yml .devcontainer/tool-versions.sh .devcontainer/.env.example; then
    printf 'The Dev Container must not depend on the published Base image.\n' >&2
    exit 1
fi

if grep -nE 'docker\.sock|/var/run/docker' .devcontainer/Dockerfile .devcontainer/devcontainer.json; then
    printf 'Docker access must come from the docker-outside-of-docker Feature.\n' >&2
    exit 1
fi

# Raw `docker exec` must resolve the nvm Node: the Dockerfile keeps a stable
# current symlink and devcontainer.json puts it first on the container PATH.
# It must not be a Dockerfile ENV or /usr/local/bin symlink, or the claude-code
# Feature (which runs afterwards and installs its own Node only when none is on
# PATH) would install claude under the nvm prefix instead of /usr/bin.
# shellcheck disable=SC2016
grep -Fq 'ln -sfn "$NVM_DIR/versions/node/v$node_version" "$NVM_DIR/current"' .devcontainer/Dockerfile \
    || { printf 'Dockerfile must link $NVM_DIR/current to the .nvmrc Node version.\n' >&2; exit 1; }
if grep -nE '^[[:space:]]*(ENV[[:space:]]+)?PATH=|/usr/local/bin/(node|npm|npx|corepack)' .devcontainer/Dockerfile; then
    printf 'The Dockerfile must not set PATH or link Node into /usr/local/bin; use containerEnv PATH.\n' >&2
    exit 1
fi
if grep -nE '(^|[^0-9.])v?[0-9]+\.[0-9]+\.[0-9]+([^0-9.]|$)' .devcontainer/devcontainer.json | grep -iE 'node|nvm'; then
    printf 'Node versions must come from .nvmrc and tool-versions.sh only.\n' >&2
    exit 1
fi
if grep -nE 'NODE_VERSION|node_version=[0-9v]|nvm (install|use|alias [a-z]+) v?[0-9]' .devcontainer/Dockerfile; then
    printf 'The Dockerfile must not hard-code a Node version.\n' >&2
    exit 1
fi

for ignore_rule in '^\*$' '^!\.nvmrc$' '^!\.devcontainer$' '^\.devcontainer/\.env$'; do
    grep -Eq "$ignore_rule" .dockerignore || { printf '.dockerignore is missing the rule matching %s\n' "$ignore_rule" >&2; exit 1; }
done

compose=.devcontainer/host-import.compose.yml
for setting in 'network_mode: none' 'read_only: true' 'no-new-privileges:true' 'pull_policy: never' 'target: host-import' 'user: root' '- bash' 'source: ./scripts/stage-host-import.sh' 'source: ./scripts/read-host-gh-keyring.sh'; do
    grep -Fq -- "$setting" "$compose" || { printf 'host-import.compose.yml is missing: %s\n' "$setting" >&2; exit 1; }
done
if grep -nE 'docker\.sock|create_host_path: true' "$compose" | grep -vE '\.codex|\.claude' | grep -E 'docker\.sock'; then
    printf 'The host-import helper must not mount the Docker socket.\n' >&2
    exit 1
fi

if grep -rnE 'base-devcontainer[:@]' .devcontainer/scripts .devcontainer/zsh .devcontainer/Dockerfile .devcontainer/devcontainer.json .devcontainer/host-import.compose.yml; then
    printf 'No script or config may reference the published Base image.\n' >&2
    exit 1
fi

# This repository is public, and a public repository cannot call a reusable
# workflow stored in the private SmartRuralP-D/workflows repository.
if grep -nE 'uses:[[:space:]]*SmartRuralP-D/workflows' .github/workflows/devcontainer.yml; then
    printf 'devcontainer.yml must not call reusable workflows from the private workflows repository.\n' >&2
    exit 1
fi
grep -q 'bash .github/scripts/prepare-devcontainer-ci.sh' .github/workflows/devcontainer.yml \
    || { printf 'devcontainer.yml must prepare its isolated configuration with prepare-devcontainer-ci.sh.\n' >&2; exit 1; }
if grep -nE 'timeout-minutes|self-hosted' .github/workflows/devcontainer.yml; then
    printf 'devcontainer.yml must not set timeout-minutes or use self-hosted runners.\n' >&2
    exit 1
fi
test -x .github/scripts/prepare-devcontainer-ci.sh || { printf '.github/scripts/prepare-devcontainer-ci.sh must be executable.\n' >&2; exit 1; }

grep -Eq '^FROM mcr\.microsoft\.com/devcontainers/base:ubuntu-24\.04 AS development$' .devcontainer/Dockerfile \
    || { printf 'The development stage must build from the Microsoft Dev Containers Ubuntu base.\n' >&2; exit 1; }
grep -Eq '^FROM ubuntu:24\.04 AS host-import$' .devcontainer/Dockerfile \
    || { printf 'The host-import helper stage is missing from the Dockerfile.\n' >&2; exit 1; }
test "$(grep -E '^FROM ' .devcontainer/Dockerfile | tail -n 1)" = 'FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04 AS development' \
    || { printf 'The development stage must be the last Dockerfile stage.\n' >&2; exit 1; }
for pin in '^ARG AGY_VERSION=[0-9]+\.[0-9]+\.[0-9]+$' '^ARG AGY_SHA256_AMD64=[0-9a-f]{64}$' '^ARG AGY_SHA256_ARM64=[0-9a-f]{64}$'; do
    grep -Eq "$pin" .devcontainer/Dockerfile || { printf 'Dockerfile is missing the pin matching %s\n' "$pin" >&2; exit 1; }
done

node <<'EOF'
const fs = require('node:fs')
const config = JSON.parse(fs.readFileSync('.devcontainer/devcontainer.json', 'utf8'))
const lock = JSON.parse(fs.readFileSync('.devcontainer/devcontainer-lock.json', 'utf8'))
const fail = (message) => { throw new Error(message) }

const expectedInitializeCommand = [
  'docker', 'compose', '-p', 'smartrural-host-import-${devcontainerId}',
  '--project-directory', '${localWorkspaceFolder}/.devcontainer', '-f',
  '${localWorkspaceFolder}/.devcontainer/host-import.compose.yml', 'run', '--rm', '--no-deps', 'host-import'
]
if (JSON.stringify(config.initializeCommand) !== JSON.stringify(expectedInitializeCommand)) fail('initializeCommand must run the host-import Compose helper')

if (config.build.dockerfile !== 'Dockerfile' || config.build.context !== '..' || config.build.target !== 'development') fail('build must use the local Dockerfile development target with the repository as context')
if ('image' in config) fail('the Dev Container must build locally, not use a prebuilt image')
const expectedPath = '/home/vscode/.nvm/current/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin'
if (config.containerEnv?.PATH !== expectedPath) fail(`containerEnv PATH must be ${expectedPath} (nvm Node first, then the image default PATH)`)
if (config.remoteUser !== 'vscode') fail('remoteUser must be vscode')

const features = Object.keys(config.features ?? {})
for (const feature of ['ghcr.io/devcontainers/features/docker-outside-of-docker:1', 'ghcr.io/anthropics/devcontainer-features/claude-code:1']) {
  if (!features.includes(feature)) fail(`Missing Feature: ${feature}`)
  if (!lock.features?.[feature]?.integrity) fail(`Feature is not locked by digest: ${feature}`)
}
if (features.length !== 2) fail('Unexpected Features; update this check with the lock file')

const requiredEnv = {
  CODEX_HOME: '/home/vscode/.codex',
  CLAUDE_CONFIG_DIR: '/home/vscode/.claude',
  AGY_STATE_DIR: '/home/vscode/.gemini',
  DOCKER_CONFIG: '/home/vscode/.docker',
  GH_CONFIG_DIR: '/home/vscode/.config/gh',
  GIT_CONFIG_GLOBAL: '/home/vscode/.config/git/config',
  LOCAL_WORKSPACE_FOLDER: '${containerWorkspaceFolder}',
  SMART_RURAL_DEVCONTAINER_HOME: '${containerWorkspaceFolder}/.devcontainer',
  ZDOTDIR: '/home/vscode/.config/smartrural-zsh',
  NODE_OPTIONS: '--dns-result-order=ipv4first',
  SMART_RURAL_LANDING_DEVCONTAINER: '1',
}
for (const [key, value] of Object.entries(requiredEnv)) if (config.containerEnv?.[key] !== value) fail(`containerEnv ${key} must be ${value}`)

const mountTargets = ['/commandhistory', '/home/vscode/.codex', '/home/vscode/.claude', '/home/vscode/.gemini', '/home/vscode/.config/gh', '/home/vscode/.config/git', '/home/vscode/.ssh', '/mnt/smartrural-host-codex', '/mnt/smartrural-host-claude', '/mnt/smartrural-host-workspace', '/mnt/smartrural-import', '/workspace/node_modules', '/home/vscode/.npm']
for (const target of mountTargets) if (!config.mounts.some((mount) => mount.includes(`target=${target},`))) fail(`Missing mount target: ${target}`)
for (const mount of ['source=smartruralp-d-github-io-node-modules,target=/workspace/node_modules,type=volume', 'source=smartruralp-d-github-io-npm-cache,target=/home/vscode/.npm,type=volume']) if (!config.mounts.includes(mount)) fail(`Missing landing-page mount: ${mount}`)
const sharedVolumes = {
  '/commandhistory': 'smartrural-base-devcontainer-shell-history',
  '/home/vscode/.codex': 'smartrural-base-devcontainer-codex-home',
  '/home/vscode/.claude': 'smartrural-base-devcontainer-claude-config',
  '/home/vscode/.gemini': 'smartrural-base-devcontainer-gemini',
  '/home/vscode/.config/gh': 'smartrural-base-devcontainer-gh',
  '/home/vscode/.config/git': 'smartrural-base-devcontainer-git',
  '/home/vscode/.ssh': 'smartrural-base-devcontainer-ssh',
}
for (const [target, source] of Object.entries(sharedVolumes)) if (!config.mounts.includes(`source=${source},target=${target},type=volume`)) fail(`Shared volume ${source} must stay mounted at ${target}`)
if (config.mounts.some((mount) => /\.ssh,target=\/home\/vscode\/\.ssh,type=bind/.test(mount))) fail('Private SSH keys must not be bind-mounted')

if (!config.forwardPorts.includes(5173) || !config.forwardPorts.includes(4173)) fail('Missing Vite ports')
if (config.postCreateCommand !== 'bash .devcontainer/scripts/post-create.sh') fail('postCreateCommand must run the local post-create script')
if (config.postStartCommand !== 'bash .devcontainer/scripts/post-start.sh') fail('postStartCommand must run the local post-start script')
EOF

printf 'PASS landing-page static Dev Container contract\n'
