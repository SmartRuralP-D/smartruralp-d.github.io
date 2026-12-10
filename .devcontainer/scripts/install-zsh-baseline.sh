#!/usr/bin/env bash

set -euo pipefail

oh_my_zsh_commit="${OH_MY_ZSH_COMMIT:-97b27bb2ec0701330b18c2d3e340b22e742b3fa8}"
powerlevel10k_version="${POWERLEVEL10K_VERSION:-v1.20.0}"
oh_my_zsh_dir="${OH_MY_ZSH_DIR:-/opt/oh-my-zsh}"
powerlevel10k_dir="${POWERLEVEL10K_DIR:-${oh_my_zsh_dir}/custom/themes/powerlevel10k}"

tmpdir="$(mktemp -d)"
cleanup() {
    rm -rf "$tmpdir"
}
trap cleanup EXIT

install_archive() {
    local url="$1"
    local target_dir="$2"

    rm -rf "$target_dir"
    mkdir -p "$target_dir"
    curl -fsSL "$url" -o "$tmpdir/archive.tar.gz"
    tar -xzf "$tmpdir/archive.tar.gz" -C "$target_dir" --strip-components=1
}

install_archive \
    "https://github.com/ohmyzsh/ohmyzsh/archive/${oh_my_zsh_commit}.tar.gz" \
    "$oh_my_zsh_dir"

install_archive \
    "https://github.com/romkatv/powerlevel10k/archive/refs/tags/${powerlevel10k_version}.tar.gz" \
    "$powerlevel10k_dir"

printf '%s\n' "$oh_my_zsh_commit" > "${oh_my_zsh_dir}/.container-version"
printf '%s\n' "$powerlevel10k_version" > "${powerlevel10k_dir}/.container-version"

test -f "${oh_my_zsh_dir}/oh-my-zsh.sh"
test -f "${powerlevel10k_dir}/powerlevel10k.zsh-theme"
