#!/usr/bin/env bash

set -euo pipefail

if [[ "$(id -u)" == 0 ]] || ! command -v sudo >/dev/null 2>&1 || ! sudo -n true >/dev/null 2>&1; then
    printf 'SKIP ensure-project-state test: needs a non-root user with passwordless sudo (run inside the Dev Container)\n'
    exit 0
fi

script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/ensure-project-state.sh"
me="$(id -un)"
if [[ "$me" != vscode ]]; then
    printf 'SKIP ensure-project-state test: must run as vscode, running as %s\n' "$me"
    exit 0
fi

tmp="$(mktemp -d)"
cleanup() {
    sudo rm -rf "$tmp"
}
trap cleanup EXIT

out="$tmp/out.log"
run_script() {
    SMART_RURAL_LANDING_NODE_MODULES_DIR="$tmp/nm" \
        SMART_RURAL_LANDING_NPM_CACHE_DIR="$tmp/npm" \
        bash "$script" >"$out" 2>&1
}
reset() {
    sudo rm -rf "$tmp/nm" "$tmp/npm" "$tmp/outside"
}
fail() {
    cat "$out" >&2 || true
    printf 'FAIL %s\n' "$1" >&2
    exit 1
}
assert_owned() {
    local path
    for path in "$@"; do
        [[ "$(stat -c %U "$path")" == vscode ]] || fail "not owned by vscode: $path"
    done
}

# Case 1: empty root-owned roots (fresh volumes).
reset
sudo mkdir -p "$tmp/nm" "$tmp/npm"
run_script || fail 'case 1: script failed'
assert_owned "$tmp/nm" "$tmp/npm"
touch "$tmp/nm/w" "$tmp/npm/w"

# Case 2: vscode-owned roots with root-owned nested content.
reset
mkdir -p "$tmp/nm" "$tmp/npm"
sudo mkdir -p "$tmp/nm/rootdir" "$tmp/npm/_cacache"
sudo touch "$tmp/nm/rootdir/f" "$tmp/npm/_cacache/f"
run_script || fail 'case 2: script failed'
assert_owned "$tmp/nm/rootdir" "$tmp/nm/rootdir/f" "$tmp/npm/_cacache" "$tmp/npm/_cacache/f"
rm "$tmp/nm/rootdir/f" "$tmp/npm/_cacache/f"

# Case 3: healthy tree is untouched and no repair happens. The roots' own
# mtime is excluded because the writability probe creates and removes a file.
reset
mkdir -p "$tmp/nm/pkg" "$tmp/npm/_cacache"
touch "$tmp/nm/pkg/f" "$tmp/npm/_cacache/f"
before="$(find "$tmp/nm" "$tmp/npm" -mindepth 1 -printf '%p %u %g %T@ %C@\n' | sort)"
run_script || fail 'case 3: script failed'
after="$(find "$tmp/nm" "$tmp/npm" -mindepth 1 -printf '%p %u %g %T@ %C@\n' | sort)"
[[ "$before" == "$after" ]] || fail 'case 3: healthy tree was modified'
! grep -qi 'repaired' "$out" || fail 'case 3: unexpected repair message'

# Case 4: symlinks are not followed out of the tree.
reset
mkdir -p "$tmp/nm" "$tmp/npm" "$tmp/outside"
sudo touch "$tmp/outside/target"
sudo mkdir "$tmp/outside/dir"
sudo touch "$tmp/outside/dir/inner"
sudo ln -s "$tmp/outside/target" "$tmp/nm/link"
sudo ln -s "$tmp/outside/dir" "$tmp/nm/dirlink"
sudo mkdir "$tmp/nm/rootdir"
run_script || fail 'case 4: script failed'
for path in "$tmp/outside/target" "$tmp/outside/dir" "$tmp/outside/dir/inner"; do
    [[ "$(stat -c %U "$path")" == root ]] || fail "case 4: symlink target was followed: $path"
done
assert_owned "$tmp/nm/rootdir"
[[ "$(stat -c %U "$tmp/nm/link")" == vscode ]] || fail 'case 4: symlink itself not repaired'

printf 'PASS ensure-project-state repairs nested ownership without following symlinks\n'
