#!/usr/bin/env bash

# Steps shared by postCreate and postStart: prepare named-volume state,
# configure Git, import the staged host configuration, and link the Zsh
# baseline. Each step is safe to repeat.
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
devcontainer_home="${SMART_RURAL_DEVCONTAINER_HOME:-$(cd "$script_dir/.." && pwd)}"

bash "$script_dir/prepare-runtime-state.sh"
bash "$script_dir/configure-workspace-git.sh"
bash "$script_dir/import-host-auth.sh"

zsh_config_dir="${ZDOTDIR:-/home/vscode/.config/smartrural-zsh}"
install -d -m 0755 "$zsh_config_dir"
ln -sfn "$devcontainer_home/zsh/.zshrc" "$zsh_config_dir/.zshrc"
ln -sfn "$devcontainer_home/zsh/.p10k.zsh" "$zsh_config_dir/.p10k.zsh"
