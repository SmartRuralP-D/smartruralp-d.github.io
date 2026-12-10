#!/usr/bin/env bash

set -euo pipefail

source .devcontainer/scripts/use-node.sh
bash .devcontainer/scripts/validate-tooling.sh
npm ci --prefer-offline --no-audit
npm run lint
npx tsc --noEmit
npm run build
npm run build:pages
npm run validate:pages

bash .devcontainer/tests/test-project-runtime.sh
bash .devcontainer/tests/test-dev-server.sh
bash .devcontainer/tests/test-docker-runtime.sh
bash .devcontainer/tests/test-node-path.sh
bash .devcontainer/tests/test-ensure-project-state.sh
bash .devcontainer/tests/test-import-host-auth-gh-token.sh
