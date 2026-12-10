# Self-contained Dev Container image for the SmartRural landing page.
#
# The `host-import` stage is the short-lived helper that host-import.compose.yml
# builds for initializeCommand. The `development` stage is the Dev Container
# itself and must stay last, so a build without a target produces it.

FROM ubuntu:24.04 AS host-import

ARG DEBIAN_FRONTEND=noninteractive

RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        jq \
        libsecret-tools \
        rsync; \
    rm -rf /var/lib/apt/lists/*

FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04 AS development

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ARG CODEX_RELEASE=latest
ARG AGY_VERSION=1.2.1
ARG AGY_SHA256_AMD64=6a2c53db6c681fc114f9a1e499e7b4771357ab2852242e56acbd43197d4807f9
ARG AGY_SHA256_ARM64=882d9160972d09a721422baa554999ad969bc9b3fa680e866a981398f937f19f
ARG OH_MY_ZSH_COMMIT=97b27bb2ec0701330b18c2d3e340b22e742b3fa8
ARG POWERLEVEL10K_VERSION=v1.20.0
ARG DEBIAN_FRONTEND=noninteractive

ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    AGY_CLI_DISABLE_AUTO_UPDATE=true \
    NVM_DIR=/home/vscode/.nvm \
    TZ=America/Recife

RUN set -eux; \
    printf '%s\n' \
        'Acquire::Retries "5";' \
        'Acquire::http::Timeout "30";' \
        'Acquire::https::Timeout "30";' \
        > /etc/apt/apt.conf.d/80-retries

RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        bash \
        bubblewrap \
        ca-certificates \
        curl \
        file \
        gh \
        git \
        gnupg \
        htop \
        iproute2 \
        iputils-ping \
        jq \
        less \
        libsecret-tools \
        lsof \
        nano \
        openssh-client \
        procps \
        rsync \
        shellcheck \
        sudo \
        tar \
        tmux \
        tzdata \
        unzip \
        vim-tiny \
        wget \
        zip \
        zsh; \
    ln -snf "/usr/share/zoneinfo/${TZ}" /etc/localtime; \
    echo "${TZ}" > /etc/timezone; \
    rm -rf /var/lib/apt/lists/*

RUN set -eux; \
    mkdir -p /opt/codex /usr/local/bin; \
    curl -fsSL https://chatgpt.com/codex/install.sh -o /tmp/codex-install.sh; \
    CODEX_HOME=/opt/codex \
    CODEX_INSTALL_DIR=/usr/local/bin \
    CODEX_NON_INTERACTIVE=1 \
    CODEX_RELEASE="${CODEX_RELEASE}" \
        sh /tmp/codex-install.sh; \
    rm -f /tmp/codex-install.sh; \
    codex --version

# The CLI is baked into the image, but a managed app-server daemon would install and update its own package in the persistent, shared Codex home. The two then drift apart and the TUI blocks on "Background server has incompatible feature settings". Containers run Codex in-process instead; a user can still opt in from the host's ~/.codex/config.toml (imported on every start, so container-side edits are reverted), which overrides this system layer.
RUN set -eux; \
    install -d -m 0755 /etc/codex; \
    { \
        echo '# Managed by the Dev Container image: keep the baked CLI and the daemon from drifting.'; \
        echo '[features]'; \
        echo 'daemon_auto_start = false'; \
    } > /etc/codex/config.toml; \
    chmod 0644 /etc/codex/config.toml

ARG TARGETARCH
RUN set -eux; \
    case "${TARGETARCH}" in \
        amd64) \
            agy_asset='agy_cli_linux_x64.tar.gz'; \
            agy_sha256="${AGY_SHA256_AMD64}"; \
            ;; \
        arm64) \
            agy_asset='agy_cli_linux_arm64.tar.gz'; \
            agy_sha256="${AGY_SHA256_ARM64}"; \
            ;; \
        *) \
            echo "unsupported AGY architecture: ${TARGETARCH}" >&2; \
            exit 1; \
            ;; \
    esac; \
    agy_url="https://github.com/google-antigravity/antigravity-cli/releases/download/${AGY_VERSION}/${agy_asset}"; \
    curl -fsSL "${agy_url}" -o /tmp/agy.tar.gz; \
    printf '%s  %s\n' "${agy_sha256}" /tmp/agy.tar.gz | sha256sum -c -; \
    mkdir -p /tmp/agy-extract; \
    tar -xzf /tmp/agy.tar.gz -C /tmp/agy-extract antigravity; \
    install -m 0755 /tmp/agy-extract/antigravity /usr/local/bin/agy; \
    rm -rf /tmp/agy.tar.gz /tmp/agy-extract; \
    # the upstream amd64 binary currently requires PCLMUL at process startup, which may fail on some virtualized CPUs
    test -x /usr/local/bin/agy

COPY .devcontainer/scripts/install-zsh-baseline.sh /tmp/install-zsh-baseline.sh

RUN set -eux; \
    OH_MY_ZSH_COMMIT="${OH_MY_ZSH_COMMIT}" \
    POWERLEVEL10K_VERSION="${POWERLEVEL10K_VERSION}" \
        bash /tmp/install-zsh-baseline.sh; \
    test -f /opt/oh-my-zsh/oh-my-zsh.sh; \
    test -f /opt/oh-my-zsh/custom/themes/powerlevel10k/powerlevel10k.zsh-theme; \
    rm -f /tmp/install-zsh-baseline.sh

RUN set -eux; \
    usermod --shell /bin/bash vscode; \
    install -d -m 0755 -o vscode -g vscode \
        /commandhistory \
        /home/vscode/.cache \
        /home/vscode/.claude \
        /home/vscode/.codex \
        /home/vscode/.gemini \
        /home/vscode/.config \
        /home/vscode/.config/gh \
        /home/vscode/.config/smartrural-zsh \
        /home/vscode/.docker; \
    { \
        echo 'export HISTFILE=/commandhistory/.bash_history'; \
        echo 'export HISTSIZE=20000'; \
        echo 'export HISTFILESIZE=20000'; \
        echo 'export HISTCONTROL=ignoreboth:erasedups'; \
        echo 'shopt -s histappend'; \
        echo 'export PATH="${HOME}/.local/bin:/usr/local/bin:${PATH}"'; \
    } > /home/vscode/.bashrc; \
    touch /commandhistory/.bash_history /commandhistory/.zsh_history; \
    chown -R vscode:vscode \
        /commandhistory/.bash_history \
        /commandhistory/.zsh_history \
        /home/vscode/.bashrc \
        /home/vscode/.claude \
        /home/vscode/.codex \
        /home/vscode/.gemini \
        /home/vscode/.config/gh \
        /home/vscode/.docker

# The nvm Node is exposed through the stable $NVM_DIR/current symlink, which devcontainer.json puts first on the container PATH so raw `docker exec` (no login shell, no env probe) resolves it too. The PATH is deliberately not an ENV here: the claude-code Feature runs after this Dockerfile, skips installing its own Node when one is on PATH and would then put `claude` under the nvm prefix instead of /usr/bin.
COPY .devcontainer/tool-versions.sh /tmp/tool-versions.sh
COPY .nvmrc /tmp/.nvmrc
COPY --chown=vscode:vscode .devcontainer/scripts/profile-nvm.sh /home/vscode/.config/smartrural-nvm.sh
COPY --chown=vscode:vscode .devcontainer/scripts/profile-nvm.zsh /home/vscode/.config/smartrural-nvm.zsh

RUN set -eux; \
    . /tmp/tool-versions.sh; \
    install -d -o vscode -g vscode "$NVM_DIR" /home/vscode/.config/smartrural-zsh; \
    su -s /bin/bash vscode -c "export NVM_DIR='$NVM_DIR'; curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/${DEVCONTAINER_NVM_VERSION}/install.sh | PROFILE=/dev/null bash"; \
    node_version="$(tr -d '[:space:]' < /tmp/.nvmrc)"; \
    case "$node_version" in ''|*[!0-9.]*|*.*.*.*) echo "Invalid Node version: $node_version" >&2; exit 1;; esac; \
    su -s /bin/bash vscode -c "export NVM_DIR='$NVM_DIR'; source \"$NVM_DIR/nvm.sh\"; nvm install '$node_version'; nvm alias default '$node_version'; npm install --global npm@${DEVCONTAINER_NPM_VERSION}; nvm cache clear"; \
    ln -sfn "$NVM_DIR/versions/node/v$node_version" "$NVM_DIR/current"; \
    printf '%s\n' 'source /home/vscode/.config/smartrural-nvm.sh' >> /home/vscode/.bashrc; \
    printf '%s\n' 'source /home/vscode/.config/smartrural-nvm.zsh' > /home/vscode/.config/smartrural-zsh/.zshenv; \
    chown vscode:vscode /home/vscode/.config/smartrural-zsh/.zshenv; \
    rm -f /tmp/tool-versions.sh

RUN set -eux; \
    chmod 0644 /home/vscode/.config/smartrural-nvm.sh /home/vscode/.config/smartrural-nvm.zsh /home/vscode/.config/smartrural-zsh/.zshenv; \
    . "$NVM_DIR/nvm.sh"; \
    node_version="$(tr -d '[:space:]' < /tmp/.nvmrc)"; \
    nvm use --silent "$node_version" >/dev/null; \
    node --version; \
    npm --version; \
    test "$("$NVM_DIR/current/bin/node" --version)" = "v$node_version"; \
    test -x "$NVM_DIR/current/bin/npm"; \
    test -x "$NVM_DIR/current/bin/npx"; \
    rm -f /tmp/.nvmrc
