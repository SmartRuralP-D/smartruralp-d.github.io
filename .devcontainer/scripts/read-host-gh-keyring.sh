#!/usr/bin/env bash
# Read exactly one GitHub CLI credential from the live Secret Service.
set -euo pipefail

username="${1:-}"
[[ "$username" =~ ^[A-Za-z0-9._-]+$ ]] || exit 2

# secret-tool keeps the Secret Service session open for the lookup and writes
# only the selected secret to stdout. Never print diagnostics or attributes.
exec secret-tool lookup service 'gh:github.com' username "$username"
