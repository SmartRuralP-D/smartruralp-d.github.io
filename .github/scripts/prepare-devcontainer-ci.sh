#!/usr/bin/env bash

# Writes an isolated copy of .devcontainer/devcontainer.json for CI to
# "$1/devcontainer.json", next to a copy of the Feature lock file. The copy
#   - drops initializeCommand, so the runner's home is never imported;
#   - gives every named volume a run-specific name, so nothing is shared with
#     other jobs or with the shared SmartRural credential volumes;
#   - replaces the host ~/.codex and ~/.claude binds with empty directories,
#     because a Docker bind fails when its source is missing;
#   - uses absolute build paths, because the copy lives outside the checkout.
set -euo pipefail

out_dir="${1:?usage: prepare-devcontainer-ci.sh <output-dir>}"
: "${TEST_ID:?TEST_ID is required}"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source_dir="$repo_root/.devcontainer"

if [[ ! "$TEST_ID" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ ]]; then
    printf 'Invalid TEST_ID: %s\n' "$TEST_ID" >&2
    exit 2
fi

install -d -m 0755 "$out_dir" "$out_dir/host-codex" "$out_dir/host-claude"

jq \
    --arg test_id "$TEST_ID" \
    --arg dockerfile "$source_dir/Dockerfile" \
    --arg context "$repo_root" \
    --arg host_codex "$out_dir/host-codex" \
    --arg host_claude "$out_dir/host-claude" \
    '
        def is_host_link: (contains("target=/mnt/smartrural-host-codex,") or contains("target=/mnt/smartrural-host-claude,"));
        del(.initializeCommand)
        | .name = $test_id
        | .build.dockerfile = $dockerfile
        | .build.context = $context
        | .mounts = ([.mounts[]
            | select(is_host_link | not)
            | if contains("type=volume") then
                capture("target=(?<target>[^,]+)").target as $target
                | sub("^source=[^,]+"; "source=" + $test_id + "-" + ($target | gsub("[^A-Za-z0-9]+"; "-")))
              else . end]
            + ["source=" + $host_codex + ",target=/mnt/smartrural-host-codex,type=bind",
               "source=" + $host_claude + ",target=/mnt/smartrural-host-claude,type=bind"])
    ' "$source_dir/devcontainer.json" > "$out_dir/devcontainer.json"

# Fail closed: every mount must be a string, and every volume must carry the
# run-specific prefix, so no shared credential volume can survive a rename
# that missed an unusual mount spelling (an object mount, "src=", a different
# key order).
jq -e --arg test_id "$TEST_ID" '
    [.mounts[]
        | select((type != "string")
            or (contains("type=volume") and (test("^source=" + $test_id + "-") | not)))]
    | length == 0
' "$out_dir/devcontainer.json" > /dev/null \
    || { printf 'Refusing to continue: a mount was not isolated for %s.\n' "$TEST_ID" >&2; exit 1; }

# The Dev Containers CLI reads the lock file beside the configuration.
cp "$source_dir/devcontainer-lock.json" "$out_dir/devcontainer-lock.json"

printf 'Wrote %s\n' "$out_dir/devcontainer.json"
