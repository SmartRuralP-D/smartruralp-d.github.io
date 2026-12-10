export HISTFILE=/commandhistory/.zsh_history
export HISTSIZE="${HISTSIZE:-20000}"
export SAVEHIST="${SAVEHIST:-20000}"
export PATH="${HOME}/.local/bin:/usr/local/bin:${PATH}"
desired_plugins=(
  git
  docker
  docker-compose
  history
)
setopt APPEND_HISTORY
setopt EXTENDED_HISTORY
setopt HIST_EXPIRE_DUPS_FIRST
setopt HIST_IGNORE_DUPS
setopt HIST_IGNORE_SPACE
setopt SHARE_HISTORY

if [[ -r "${ZSH:-/opt/oh-my-zsh}/oh-my-zsh.sh" ]]; then
  export ZSH="${ZSH:-/opt/oh-my-zsh}"
  export ZSH_DISABLE_COMPFIX=true
  DISABLE_AUTO_UPDATE=true
  DISABLE_UPDATE_PROMPT=true
  plugins=()
  for plugin in "${desired_plugins[@]}"; do
    if [[ -d "${ZSH}/plugins/${plugin}" || -d "${ZSH_CUSTOM:-${ZSH}/custom}/plugins/${plugin}" ]]; then
      plugins+=("${plugin}")
    else
      print -ru2 -- "Dev Container Zsh plugin unavailable: ${plugin}"
    fi
  done

  if [[ -r "${ZSH}/custom/themes/powerlevel10k/powerlevel10k.zsh-theme" ]]; then
    export ZSH_THEME=powerlevel10k/powerlevel10k
  else
    unset ZSH_THEME
  fi

  source "${ZSH}/oh-my-zsh.sh"
else
  plugins=()
fi

if [[ -r "${ZDOTDIR:-$HOME}/.p10k.zsh" ]]; then
  source "${ZDOTDIR:-$HOME}/.p10k.zsh"
fi
