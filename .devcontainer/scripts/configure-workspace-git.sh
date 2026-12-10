#!/usr/bin/env bash
set -euo pipefail
workspace="${LOCAL_WORKSPACE_FOLDER:-}"
[[ -n "$workspace" && -e "$workspace/.git" ]] || exit 0
if ! git config --global --get-all safe.directory 2>/dev/null | grep -Fxq "$workspace"; then
    git config --global --add safe.directory "$workspace"
fi
