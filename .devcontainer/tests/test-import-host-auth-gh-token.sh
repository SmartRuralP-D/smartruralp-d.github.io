#!/usr/bin/env bash

set -euo pipefail

for tool in bash git jq rsync; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        printf 'SKIP import-host-auth GH token validation: %s not available\n' "$tool"
        exit 0
    fi
done

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
import_script="$script_dir/../scripts/import-host-auth.sh"
work_root="$(mktemp -d)"
trap 'rm -rf "$work_root"' EXIT

fail() {
    printf 'FAIL %s\n' "$*" >&2
    exit 1
}

# Runs the importer in a fully throwaway environment.
# $1 = case name, $2 = stub gh behaviour (accept|reject)
run_case() {
    local name="$1"
    local behaviour="$2"
    local root="$work_root/$name"

    mkdir -p "$root/home/.config/git" "$root/bin" "$root/staging/gh" "$root/staging/ssh" "$root/staging/git"
    printf '{"sources":{"ghAuth":"environment"}}\n' >"$root/staging/manifest.json"
    printf 'ghp_dummy_not_real' >"$root/staging/gh/token"
    chmod 600 "$root/staging/gh/token"
    printf 'Host dummy\n  HostName example.invalid\n' >"$root/staging/ssh/config"

    # Stub gh: "reject" fails every call; "accept" succeeds for login/status/api.
    cat >"$root/bin/gh" <<STUB
#!/usr/bin/env bash
if [[ "$behaviour" == reject ]]; then
    exit 1
fi
case "\$1 \$2" in
    "auth login")
        cat >/dev/null
        mkdir -p "\$GH_CONFIG_DIR"
        printf 'github.com:\n    user: dummy\n' >"\$GH_CONFIG_DIR/hosts.yml"
        ;;
    "auth status") exit 0 ;;
    api*) printf 'dummy\n' ;;
esac
exit 0
STUB
    chmod +x "$root/bin/gh"

    set +e
    env -i PATH="$root/bin:$PATH" HOME="$root/home" \
        SMART_RURAL_HOST_IMPORT_STAGING_DIR="$root/staging" \
        SMART_RURAL_GIT_IMPORT_DIR="$root/staging/git" \
        SMART_RURAL_CODEX_IMPORT_DIR="$root/staging/codex" \
        SMART_RURAL_AGY_IMPORT_DIR="$root/staging/agy" \
        SMART_RURAL_GH_IMPORT_DIR="$root/staging/gh" \
        SMART_RURAL_GH_TOKEN_IMPORT_FILE="$root/staging/gh/token" \
        SMART_RURAL_SSH_IMPORT_DIR="$root/staging/ssh" \
        SMART_RURAL_HOST_CODEX_LINK_DIR="$root/none-codex" \
        SMART_RURAL_HOST_CLAUDE_LINK_DIR="$root/none-claude" \
        GIT_CONFIG_GLOBAL="$root/home/.config/git/config" \
        GH_CONFIG_DIR="$root/home/.config/gh" \
        CODEX_HOME="$root/home/.codex" \
        CLAUDE_CONFIG_DIR="$root/home/.claude" \
        AGY_STATE_DIR="$root/home/.gemini" \
        bash "$import_script" >"$root/out.log" 2>"$root/err.log"
    status=$?
    set -e
    case_root="$root"
}

marker_of() {
    cat "$case_root/home/.config/gh/.smartrural-host-auth-imported"
}

# Case 1: rejected explicit token must degrade, not abort.
run_case rejected reject
[[ "$status" -eq 0 ]] || fail "rejected token: importer exited $status; stderr: $(cat "$case_root/err.log")"
grep -q '^ERROR GH auth bootstrap failed: host token could not be imported' "$case_root/err.log" \
    || fail 'rejected token: bootstrap ERROR line missing'
grep -q '^ERROR GH auth rejected: explicit host credential is not usable; keyring fallback was not attempted' "$case_root/err.log" \
    || fail 'rejected token: rejection ERROR line missing'
[[ "$(marker_of)" == invalid-explicit-token ]] || fail "rejected token: marker is '$(marker_of)'"
[[ ! -e "$case_root/home/.config/gh/hosts.yml" ]] || fail 'rejected token: hosts.yml present'
[[ ! -e "$case_root/staging/gh/token" ]] || fail 'rejected token: token left in staging'
[[ -s "$case_root/home/.ssh/config" ]] || fail 'rejected token: ssh config was not imported'
grep -q ghp_dummy "$case_root/out.log" "$case_root/err.log" && fail 'rejected token: token echoed in output'
[[ -z "$(find "$case_root/staging" -mindepth 1 -maxdepth 1 ! -name manifest.json)" ]] \
    || fail 'rejected token: staging was not consumed'

# Case 2 (control): accepted token is imported.
run_case accepted accept
[[ "$status" -eq 0 ]] || fail "accepted token: importer exited $status; stderr: $(cat "$case_root/err.log")"
[[ "$(marker_of)" == repaired-from-host-token ]] || fail "accepted token: marker is '$(marker_of)'"
[[ ! -e "$case_root/staging/gh/token" ]] || fail 'accepted token: token left in staging'
[[ -s "$case_root/home/.ssh/config" ]] || fail 'accepted token: ssh config was not imported'

printf 'PASS import-host-auth GH token validation\n'
