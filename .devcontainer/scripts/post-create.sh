#!/usr/bin/env bash

set -euo pipefail

repo_root=/workspace
if [[ ! -d "$repo_root" ]]; then
    repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fi
cd "$repo_root"

echo "SmartRural Landing Page Dev Container"

bash .devcontainer/scripts/prepare-container.sh

echo
echo "Developer diagnostics"
echo "---------------------"
DEVCONTAINER_LIFECYCLE_PHASE=post-create bash .devcontainer/scripts/doctor.sh

source .devcontainer/scripts/use-node.sh
bash .devcontainer/scripts/ensure-project-state.sh

if [[ ! -f package-lock.json ]]; then
    printf 'package-lock.json is required for reproducible Dev Container setup.\n' >&2
    exit 1
fi

npm ci --prefer-offline --no-audit
printf '\nSmartRural landing-page Dev Container post-create completed successfully.\n'
