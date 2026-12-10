# CI/CD Workflows

This repository uses GitHub Actions to validate the React/TanStack Start landing page before changes reach `dev` or `main`.

## Workflow map

| Workflow | Trigger                                                         | Responsibility                                                                                                                            |
| -------- | --------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------- |
| `ci.yml` | Pull requests to `dev`/`main`, plus manual dispatch | Installs the locked npm dependency graph, runs ESLint, runs TypeScript validation, and builds the application. |
| `devcontainer.yml` | Pull requests to `dev`/`main` that touch Dev Container or validation inputs, plus manual dispatch | Validates the static Dev Container contract, builds the Dev Container, and runs the project validation and post-start inside it. |

The CI workflow runs on `ubuntu-latest` and skips draft pull requests. It reads the Node.js version from [`.nvmrc`](../../.nvmrc), uses npm caching through `actions/setup-node`, and scopes obsolete pull-request runs through a concurrency group. GitHub Pages deployment is handled by [pages.yml](pages.yml), which builds and validates `.output/public/`, copies in `CNAME`, and uploads that directory as the Pages artifact. The CI workflow validates the application build.

## Dev Container workflow

[devcontainer.yml](devcontainer.yml) runs on pull requests to `main` or `dev` (draft pull requests are skipped) that change `.devcontainer/**`, `.github/scripts/prepare-devcontainer-ci.sh`, `.github/workflows/devcontainer.yml`, `.gitattributes`, `.dockerignore`, `.nvmrc`, `package.json`, `package-lock.json`, `scripts/**`, or `vite.config.ts` (the inputs `validate-project.sh` builds and validates), excluding Markdown and MDX files, and on manual dispatch. It runs on `ubuntu-latest`. It does not call the shared reusable workflows: they live in a private repository, which a workflow in this public repository cannot call, and the previous version failed at startup with "workflow was not found".

The job runs `bash .devcontainer/scripts/validate.sh static` on the host, installs the Dev Containers CLI at `DEVCONTAINER_CLI_VERSION` from [tool-versions.sh](../../.devcontainer/tool-versions.sh), and generates an isolated configuration with [prepare-devcontainer-ci.sh](../scripts/prepare-devcontainer-ci.sh). That script owns what the copy changes: no `initializeCommand`, run-specific volume names, empty directories for the host credential binds, absolute build paths, and the Feature lock file copied beside it. `devcontainer up --frozen-lockfile` makes CI honour [devcontainer-lock.json](../../.devcontainer/devcontainer-lock.json). The job then runs `validate-project.sh` in the container, reopens it with `--expect-existing-container` to run `post-start.sh`, and always removes the test containers and volumes labelled or named with the run's `TEST_ID`. See the [Dev Container README](../../.devcontainer/README.md) for what the validation checks.
