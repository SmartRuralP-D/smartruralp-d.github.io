#!/usr/bin/env bash
# Runs inside the short-lived Compose helper, never on the host.
set -euo pipefail
umask 077

staging="${SMART_RURAL_HOST_IMPORT_STAGING_DIR:-/mnt/smartrural-import}"
home="${SMART_RURAL_HOST_HOME_MOUNT:-/host/home}"
dbus_socket="${SMART_RURAL_HOST_DBUS_SOCKET_MOUNT:-/host/dbus/bus}"
# The consumer lifecycle runs as the contract's remote user, not as this root
# Compose helper. Dev Containers may remap that user to the host UID, so do not
# assume the image's usual uid 1000. The mounted host home is the shared,
# cross-platform hint for the target UID/GID; retain 1000 as the Docker Desktop
# fallback when that mount does not expose a non-root numeric owner.
staging_uid="${SMART_RURAL_HOST_IMPORT_UID:-}"
staging_gid="${SMART_RURAL_HOST_IMPORT_GID:-}"
if [[ ! "$staging_uid" =~ ^[1-9][0-9]*$ ]]; then
  staging_uid="$(stat -c '%u' "$home" 2>/dev/null || true)"
fi
if [[ ! "$staging_gid" =~ ^[1-9][0-9]*$ ]]; then
  staging_gid="$(stat -c '%g' "$home" 2>/dev/null || true)"
fi
[[ "$staging_uid" =~ ^[1-9][0-9]*$ ]] || staging_uid=1000
[[ "$staging_gid" =~ ^[1-9][0-9]*$ ]] || staging_gid="$staging_uid"
find "$staging" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + 2>/dev/null || true
install -d -m 0700 -o "$staging_uid" -g "$staging_gid" "$staging"

declare -A source_class=()
pick_source() {
    local name="$1" default="$2" override="${3:-}" mount="${4:-}"
    if [[ -n "$override" ]]; then
        [[ -e "$mount" ]] || { printf 'ERROR explicit %s override is not available in the helper container\n' "$name" >&2; exit 2; }
        source_class["$name"]=override; picked_source="$mount"; return
    fi
    source_class["$name"]=default; picked_source="$home/$default"
}
# Copy a portable tree below $1 (or only the named roots after $2), following
# symlinks. rsync -L aborts on a dangling link and unrolls a directory loop
# about 40 levels deep, so one broken host link blocked every container start.
# find -L lists only what can be copied: it reports and skips loops, and warns
# for each dangling link, so rsync never sees them. Other errors still fail.
copy_tree() {
  local source="$1" target="$2" root link unreadable
  shift 2
  local -a roots=()
  [[ -d "$source" ]] || return 0
  for root in "${@:-.}"; do
    if [[ -e "$source/$root" || -L "$source/$root" ]]; then roots+=("$root"); fi
  done
  ((${#roots[@]})) || return 0
  install -d -m 0700 "$target"
  while IFS= read -r -d '' link; do
    printf 'WARN skipped broken symlink %s\n' "$link" >&2
  done < <(cd "$source" && find -L "${roots[@]}" -type l -print0)
  # find would list an unreadable directory but not its contents; fail as
  # rsync did instead of staging it empty.
  unreadable="$(cd "$source" && { find -L "${roots[@]}" -type d ! -readable -print -quit 2>/dev/null || true; })"
  if [[ -n "$unreadable" ]]; then
    printf 'ERROR host import cannot read directory %s\n' "$source/$unreadable" >&2
    return 1
  fi
  rsync -aL --no-owner --no-group --from0 --files-from=<(
    cd "$source" && find -L "${roots[@]}" ! -path . \( -type f -o -type d \) -print0 2>/dev/null
  ) -- "$source"/ "$target"/
}
copy_file() { local source="$1" target="$2"; [[ -s "$source" ]] || return 0; install -d -m 0700 "$(dirname "$target")"; cp -fL -- "$source" "$target"; }
require_explicit_override() {
  local name="$1" source="$2" kind="$3"
  [[ -n "${!name:-}" ]] || return 0
  case "$kind" in
    codex) [[ -d "$source" ]] && find "$source" -type f \( -name auth.json -o -name config.toml -o -name AGENTS.md \) -print -quit | grep -q . ;;
    gh) [[ -d "$source" && -s "$source/hosts.yml" ]] ;;
    agy) [[ -d "$source" ]] && find "$source" -type f \( -path '*/antigravity-cli/settings.json' -o -name GEMINI.md \) -print -quit | grep -q . ;;
    git) [[ -f "$source" && -r "$source" && -s "$source" ]] ;;
    ssh) [[ -d "$source" ]] && { [[ -s "$source/config" ]] || [[ -s "$source/known_hosts" ]]; } ;;
  esac || { printf 'ERROR explicit %s override has no eligible portable state\n' "$kind" >&2; exit 2; }
}

run_as_host_user() {
  local host_uid host_user

  host_uid="$(stat -c '%u' "$home" 2>/dev/null || true)"
  [[ "$host_uid" =~ ^[0-9]+$ ]] || return 1
  [[ "$host_uid" != 0 ]] || return 1
  host_user="$(getent passwd "$host_uid" | cut -d: -f1)"
  [[ -n "$host_user" ]] || return 1
  command -v runuser >/dev/null 2>&1 || return 1
  runuser -u "$host_user" -- "$@"
}

retrieve_live_host_gh_token() {
  local token gh_user

  [[ "$(uname -s)" == Linux ]] || return 1
  [[ -n "${SMART_RURAL_HOST_DBUS_SOCKET:-}" ]] || return 1
  [[ -S "$dbus_socket" ]] || return 1
  [[ -d "$gh" && -s "$gh/hosts.yml" ]] || return 1

  gh_user="$(awk -F': *' '/^[[:space:]]+user:/ {print $2; exit}' "$gh/hosts.yml")"
  [[ "$gh_user" =~ ^[A-Za-z0-9._-]+$ ]] || return 1

  if ! token="$(run_as_host_user env \
      HOME="$home" \
      GH_CONFIG_DIR="$gh" \
      XDG_RUNTIME_DIR="$(dirname "$dbus_socket")" \
      DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$dbus_socket}" \
      "${SMART_RURAL_HOST_GH_KEYRING_HELPER:-/usr/local/share/smartrural/devcontainer/scripts/read-host-gh-keyring.sh}" \
      "$gh_user" 2>/dev/null | tr -d '\r\n')"; then
    return 1
  fi
  [[ -n "$token" ]] || return 1

  install -d -m 0700 "$staging/gh"
  printf '%s' "$token" > "$staging/gh/token"
  chmod 600 "$staging/gh/token"
  return 0
}

pick_source CODEX .codex "${SMART_RURAL_HOST_CODEX_DIR:-}" /host/overrides/codex; codex="$picked_source"
require_explicit_override SMART_RURAL_HOST_CODEX_DIR "$codex" codex
if [[ -d "$codex" ]]; then
  install -d -m 0700 "$staging/codex"
  # auth.json is never staged: its refresh token is single-use, so a copy forks
  # the login. The Dev Container links the live host file instead.
  copy_tree "$codex" "$staging/codex" config.toml installation_id version.json .codex-global-state.json .personality_migration AGENTS.md rules memories
fi
pick_source AGY .gemini "${SMART_RURAL_HOST_AGY_DIR:-}" /host/overrides/agy; agy="$picked_source"
require_explicit_override SMART_RURAL_HOST_AGY_DIR "$agy" agy
for p in antigravity-cli/settings.json antigravity-cli/keybindings.json antigravity-cli/plugins antigravity-cli/skills antigravity-cli/rules config/mcp_config.json GEMINI.md; do
  if [[ -f "$agy/$p" ]]; then
    copy_file "$agy/$p" "$staging/agy/$p"
  elif [[ -d "$agy/$p" ]]; then
    copy_tree "$agy/$p" "$staging/agy/$p"
  fi
done
pick_source GH .config/gh "${SMART_RURAL_HOST_GH_DIR:-}" /host/overrides/gh; gh="$picked_source"
require_explicit_override SMART_RURAL_HOST_GH_DIR "$gh" gh
[[ -d "$gh" ]] || gh="$home/AppData/Roaming/GitHub CLI"
for gh_file in hosts.yml config.yml; do
  copy_file "$gh/$gh_file" "$staging/gh/$gh_file"
done
# GitHub CLI may keep the usable credential in the host credential store rather
# than hosts.yml. A host-provided GH_TOKEN/GITHUB_TOKEN is the portable,
# cross-platform path. On Linux, the optional single session-bus socket allows
# this ephemeral helper to ask gh for exactly the GitHub CLI credential.
if [[ -n "${SMART_RURAL_HOST_GH_TOKEN:-}" ]]; then
  install -d -m 0700 "$staging/gh"
  printf '%s' "$SMART_RURAL_HOST_GH_TOKEN" > "$staging/gh/token"
  chmod 600 "$staging/gh/token"
  source_class[GH_AUTH]=environment
elif retrieve_live_host_gh_token; then
  source_class[GH_AUTH]=linux-keyring
else
  source_class[GH_AUTH]=none
  if [[ "$(uname -s)" == Linux && -n "${SMART_RURAL_HOST_DBUS_SOCKET:-}" ]]; then
    printf 'INFO GH Secret Service forwarding unavailable; GH will remain logged out unless a host token is supplied\n' >&2
  fi
fi
pick_source GIT .gitconfig "${SMART_RURAL_HOST_GIT_CONFIG:-}" /host/overrides/git-config; git_config="$picked_source"
require_explicit_override SMART_RURAL_HOST_GIT_CONFIG "$git_config" git
[[ -f "$git_config" ]] || git_config="$home/.config/git/config"
copy_file "$git_config" "$staging/git/config"
pick_source SSH .ssh "${SMART_RURAL_HOST_SSH_DIR:-}" /host/overrides/ssh; ssh="$picked_source"
require_explicit_override SMART_RURAL_HOST_SSH_DIR "$ssh" ssh
copy_file "$ssh/config" "$staging/ssh/config"
copy_file "$ssh/known_hosts" "$staging/ssh/known_hosts"
copy_file "$ssh/known_hosts.old" "$staging/ssh/known_hosts.old"
# Private keys are intentionally never selected, including from overrides.

jq -n --arg contract '2026-10-09.1' --arg timestamp "$(date -u +%FT%TZ)" \
  --arg codex "${source_class[CODEX]}" --arg agy "${source_class[AGY]}" --arg gh "${source_class[GH]}" --arg gh_auth "${source_class[GH_AUTH]}" --arg git "${source_class[GIT]}" --arg ssh "${source_class[SSH]}" \
  '{contractVersion:$contract,timestamp:$timestamp,sources:{codex:$codex,agy:$agy,gh:$gh,ghAuth:$gh_auth,git:$git,ssh:$ssh}}' > "$staging/manifest.json"
chown -R "$staging_uid:$staging_gid" "$staging"
chmod -R go-rwx "$staging"
