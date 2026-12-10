# SmartRural Landing Page Dev Container

This Dev Container is a complete, repo-owned setup with no dependency on a published base image. It builds from `mcr.microsoft.com/devcontainers/base:ubuntu-24.04` and provides the shells, tools, host import, credential sharing, lifecycle, diagnostics, Node.js, npm, Vite ports, and validation for the SmartRural landing page.

## Ownership

| Area | Owner file |
| --- | --- |
| Image: apt tools, Codex CLI, AGY CLI, Oh My Zsh and Powerlevel10k baseline, NVM, Node.js, npm | [Dockerfile](Dockerfile), [.dockerignore](../.dockerignore) |
| Docker client and Claude Code | Features in [devcontainer.json](devcontainer.json), locked by digest in [devcontainer-lock.json](devcontainer-lock.json) |
| Mounts, environment, ports, lifecycle commands, VS Code settings | [devcontainer.json](devcontainer.json) |
| Host import helper | [host-import.compose.yml](host-import.compose.yml), [.env.example](.env.example), [stage-host-import.sh](scripts/stage-host-import.sh), [read-host-gh-keyring.sh](scripts/read-host-gh-keyring.sh) |
| Lifecycle, import, Git, runtime state | [prepare-container.sh](scripts/prepare-container.sh) (shared by [post-create.sh](scripts/post-create.sh) and [post-start.sh](scripts/post-start.sh)), [prepare-runtime-state.sh](scripts/prepare-runtime-state.sh), [configure-workspace-git.sh](scripts/configure-workspace-git.sh), [import-host-auth.sh](scripts/import-host-auth.sh) |
| Diagnostics | [doctor.sh](scripts/doctor.sh) |
| Zsh baseline | [install-zsh-baseline.sh](scripts/install-zsh-baseline.sh), [zsh/](zsh) |
| Validation | [validate.sh](scripts/validate.sh), [validate-tooling.sh](scripts/validate-tooling.sh), [validate-project.sh](scripts/validate-project.sh), [tests/](tests) |

The host-import, authentication, and diagnostic scripts were vendored from base-devcontainer v1.9.4 ([host-integration.md](https://github.com/SmartRuralP-D/base-devcontainer/blob/v1.9.4/docs/host-integration.md), [authentication.md](https://github.com/SmartRuralP-D/base-devcontainer/blob/v1.9.4/docs/authentication.md)). Upstream fixes are no longer inherited; port them by hand. Local divergences from v1.9.4: [doctor.sh](scripts/doctor.sh) calls `record_fail` instead of the undefined `record_failure` (residual staging reports a failure instead of exiting with status 127) and defaults `SMART_RURAL_DEVCONTAINER_HOME` to the repository's `.devcontainer`; [import-host-auth.sh](scripts/import-host-auth.sh) leaves GitHub CLI logged out (`DEGRADED`) when an explicit host token (an exported `GH_TOKEN` or the Linux keyring token) is rejected instead of aborting the import and the container start; [zsh/.zshrc](zsh/.zshrc) no longer sources the Base `nvm-env.sh` hook.

Scripts run from the workspace (`SMART_RURAL_DEVCONTAINER_HOME=/workspace/.devcontainer`), so editing a lifecycle script needs no image rebuild. Changes to the Dockerfile, Features, or tool versions do.

## Host prerequisites

- Docker Engine or Docker Desktop with Docker Compose v2.24 or newer (long bind syntax with `bind.create_host_path: false`; no repository check enforces the version).
- VS Code with the Dev Containers extension, or the Dev Containers CLI.
- Host `~/.codex` and `~/.claude` are created by the helper when missing. On Linux engines a directory created this way starts root-owned until postCreate hands it to the container user; if the first start is cancelled before then, run `sudo chown "$USER": ~/.claude ~/.codex`.
- On Windows, the client must see exactly one of `HOME` or `USERPROFILE`.

## Host import

`initializeCommand` runs `docker compose run --rm --no-deps host-import` from [host-import.compose.yml](host-import.compose.yml). The `host-import` Dockerfile stage is built locally on first use as `smartruralp-d-github-io-host-import:local` (`pull_policy: never`, no registry pull). The helper runs as root with no network, a read-only root filesystem, and `no-new-privileges`; it mounts the host home read-only and copies an allowlisted subset (Git identity keys, SSH `config` and `known_hosts`, GitHub CLI `config.yml`, AGY and Codex portable files) into a per-Dev-Container staging volume. [post-create.sh](scripts/post-create.sh) and [post-start.sh](scripts/post-start.sh) run [import-host-auth.sh](scripts/import-host-auth.sh), which imports the staged files into the named volumes. Private SSH keys, keyring databases, and Codex `auth.json` are never copied.

The helper scripts are bind-mounted, so editing them needs no rebuild. After changing the `host-import` stage, run `docker rmi smartruralp-d-github-io-host-import:local` on the host so Compose rebuilds it.

Normal users need no `.env`. For a nonstandard layout, copy [.env.example](.env.example) to `.devcontainer/.env` and set only what differs. The supported variables are `SMART_RURAL_HOST_HOME`, `SMART_RURAL_HOST_CODEX_DIR`, `SMART_RURAL_HOST_GH_DIR`, `SMART_RURAL_HOST_AGY_DIR`, `SMART_RURAL_HOST_GIT_CONFIG`, `SMART_RURAL_HOST_SSH_DIR`, and `SMART_RURAL_HOST_DBUS_SOCKET` (Linux session-bus socket for a keyring-backed `gh`). Never put credentials in `.env`. For a keyring-backed `gh` on any host, export `GH_TOKEN` (or `GITHUB_TOKEN`) in the host environment before launching; the helper consumes it transiently.

The helper runs as root and executes the repository's own `stage-host-import.sh`, so only run it from a checkout you trust. The vendored upstream documents above describe the detailed import rules, per-tool files, override failures, and SSH agent forwarding.

## Credential sharing

Codex rotates its refresh token on every refresh, so a copy of `auth.json` would be rejected after whichever side refreshes second. The container therefore never copies credentials: on each start [import-host-auth.sh](scripts/import-host-auth.sh) symlinks `/home/vscode/.codex/auth.json` to the host file bind-mounted at `/mnt/smartrural-host-codex`, and `/home/vscode/.claude/.credentials.json` to the file under `/mnt/smartrural-host-claude`. The host and every container share one live credential.

- `codex login` in the container writes the host file through the link. `codex logout` anywhere revokes the shared token for the host and every container.
- A regular credential file found in a volume is a forked copy; it is moved aside as `*.replaced-by-host-link` (or handed to the host when the host has no login) and replaced by the link.
- Claude Code is linked only when its login is file-backed.
- [doctor.sh](scripts/doctor.sh) reports linkage and presence, not validity; run `bash .devcontainer/scripts/doctor.sh` in the container.

## Shared volumes

The named volumes keep the `smartrural-base-devcontainer-*` names (shell history, Codex, Claude Code, AGY, `gh`, Git, SSH state; see `mounts` in [devcontainer.json](devcontainer.json)) so state persists and stays shared with other SmartRural Dev Containers on the same Docker host. They hold real credentials: do not delete them for a single-repo reset. Only the staging volume is per Dev Container. `/home/vscode/.docker` is not a volume.

## Project setup

| Item | Value | Source |
| --- | --- | --- |
| Node.js | `24.20.0`, installed into the image | [.nvmrc](../.nvmrc) |
| NVM, npm | `v0.40.3`, `11.19.1` | [tool-versions.sh](tool-versions.sh) |
| Volumes | `smartruralp-d-github-io-node-modules` at `/workspace/node_modules`; `smartruralp-d-github-io-npm-cache` at `/home/vscode/.npm` | [devcontainer.json](devcontainer.json) |
| Container environment | `NODE_OPTIONS=--dns-result-order=ipv4first`, `SMART_RURAL_LANDING_DEVCONTAINER=1`, and a `PATH` that starts with `/home/vscode/.nvm/current/bin` (a symlink to the `.nvmrc` Node) so a raw `docker exec` does not fall back to the Claude Code Feature's system Node. It is `containerEnv`, not a Dockerfile `ENV`, so the Feature install is unaffected; the rest of that value repeats the base image's default `PATH` and must be updated with it. | [devcontainer.json](devcontainer.json), [Dockerfile](Dockerfile) |
| Ports | `5173` Vite dev server, `4173` Vite preview | [devcontainer.json](devcontainer.json) |

`postCreateCommand` runs [post-create.sh](scripts/post-create.sh): shared preparation, `doctor.sh`, Node activation, [ensure-project-state.sh](scripts/ensure-project-state.sh), a `package-lock.json` check, and `npm ci --prefer-offline --no-audit`. `postStartCommand` runs [post-start.sh](scripts/post-start.sh): shared preparation, the login shell (`DEVCONTAINER_SHELL`, `bash` or `zsh`, default `bash`), Node activation, and state checks.

Start Vite in the container with `npm run dev -- --host 0.0.0.0`, then open forwarded port `5173`.

## Changing pinned tools

| Tool | Where to change | Notes |
| --- | --- | --- |
| AGY CLI | `AGY_VERSION`, `AGY_SHA256_AMD64`, `AGY_SHA256_ARM64` in [Dockerfile](Dockerfile) | Update the version and both digests together; the build verifies the download with `sha256sum`. |
| Codex CLI | `CODEX_RELEASE` in [Dockerfile](Dockerfile) | Defaults to `latest`, so a rebuild picks up the newest release. |
| Features | [devcontainer.json](devcontainer.json), then [devcontainer-lock.json](devcontainer-lock.json) | Regenerate the lock file with the Dev Containers tooling and commit it. |
| NVM, npm | [tool-versions.sh](tool-versions.sh) | Keep `npm` aligned with [package-lock.json](../package-lock.json). |
| Node.js | [.nvmrc](../.nvmrc) | Must be a full `x.y.z` version. |
| Oh My Zsh, Powerlevel10k | `OH_MY_ZSH_COMMIT`, `POWERLEVEL10K_VERSION` in [Dockerfile](Dockerfile) | Pinned by commit and tag. |

Rebuild the container after any of these changes, for example with `devcontainer up --workspace-folder . --remove-existing-container`.

## Validation

| Command | Runs in | Checks |
| --- | --- | --- |
| `bash .devcontainer/scripts/validate.sh static` | Host | Shell, Zsh, and `.nvmrc` syntax, required assets, and the local contract in [test-static-validation.sh](tests/test-static-validation.sh) (no Base image reference, Dockerfile stages and AGY pins, `devcontainer.json` and lock file). Needs `zsh`, `node`, `git`. |
| `bash .devcontainer/scripts/validate.sh runtime` | Container | [validate-project.sh](scripts/validate-project.sh): [validate-tooling.sh](scripts/validate-tooling.sh) (required commands and state directories), `npm ci`, lint, `tsc`, build, `build:pages`, `validate:pages`, then Node, Vite on `5173`, and Docker, Compose, and Buildx checks, plus [test-node-path.sh](tests/test-node-path.sh) (non-login shells resolve the `.nvmrc` Node), [test-ensure-project-state.sh](tests/test-ensure-project-state.sh) (nested root-owned volume content is repaired) and [test-import-host-auth-gh-token.sh](tests/test-import-host-auth-gh-token.sh) (a rejected explicit GitHub token does not abort the import). |

`validate-project.sh` runs `build:pages` and `validate:pages`; generated files stay under the gitignored `.output/public/` directory and do not appear in the worktree diff. CI runs [devcontainer.yml](../.github/workflows/devcontainer.yml) on `.devcontainer/` changes through the reusable [devcontainer-consumer.yml](https://github.com/SmartRuralP-D/workflows/blob/main/docs/devcontainer-consumer.md) workflow, pinned in that file.

## Failure boundaries

- After a missing `.nvmrc` version error, rebuild with `devcontainer up --workspace-folder . --remove-existing-container`, not `nvm install`.
- `ensure-project-state.sh` repairs volume ownership with `sudo` and fails when `sudo` is unavailable.
- If the host cannot reach the page, confirm that Vite listens on container port `5173`.
- A host path that does not exist fails at the Compose bind; an explicit override with no eligible portable state fails the helper.

### Known gaps

- `DEVCONTAINER_CLI_VERSION` in `tool-versions.sh` is unused.
- `.github/workflows/README.md` omits `devcontainer.yml`.
- Base's own unit tests for the vendored host-import scripts were not ported; only the static contract and runtime checks above cover them.
- Reopening a running container re-runs the host import without running postStart, so `doctor.sh` reports `Host import staging ERROR payload remains` until the next start.
- CI still runs through the shared `devcontainer-consumer.yml` workflow, which is maintained outside this repository.

## Related documents

- [Documentation index](../docs/README.md)
- [CI/CD workflows](../.github/workflows/README.md)
