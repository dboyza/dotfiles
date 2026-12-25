# Configure interactive shell paths, completion, key routing, plugins, and prompt.
# Section: PATH
path_prepend() {
  [ -d "$1" ] || return
  case ":$PATH:" in
    *":$1:"*) ;;
    *) PATH="$1:$PATH" ;;
  esac
}
path_prepend "$HOME/.local/bin"
path_prepend "$HOME/.opencode/bin"
path_prepend "/etc/profiles/per-user/$USER/bin"
path_prepend "$HOME/.nix-profile/bin"
unfunction path_prepend
export PATH

for hm_session_vars in \
  "$HOME/.nix-profile/etc/profile.d/hm-session-vars.sh" \
  "/etc/profiles/per-user/$USER/etc/profile.d/hm-session-vars.sh"; do
  if [ -r "$hm_session_vars" ]; then
    source "$hm_session_vars"
    break
  fi
done
unset hm_session_vars

# Initialize Homebrew before putting the managed agent launchers first.
case $(uname -s 2>/dev/null) in
  Darwin*)
    for homebrew_binary in /opt/homebrew/bin/brew /usr/local/bin/brew; do
      if [ -x "$homebrew_binary" ]; then
        eval "$("$homebrew_binary" shellenv)"
        break
      fi
    done
    unset homebrew_binary
    for homebrew_tool_path in \
      "$HOMEBREW_PREFIX/opt/make/libexec/gnubin" \
      "$HOMEBREW_PREFIX/opt/unzip/bin" \
      "$HOMEBREW_PREFIX/opt/curl/bin"; do
      if [ -d "$homebrew_tool_path" ]; then
        path=("$homebrew_tool_path" "${(@)path:#$homebrew_tool_path}")
      fi
    done
    unset homebrew_tool_path
    ;;
esac
path=("$HOME/.local/bin" "${(@)path:#$HOME/.local/bin}")
export PATH

# Section: History
HISTFILE="$HOME/.zsh_history"
HISTSIZE=50000
SAVEHIST=50000
setopt append_history share_history hist_ignore_dups hist_ignore_space hist_reduce_blanks

# Section: Completion
mkdir -p "$HOME/.cache/zsh"
zstyle ':completion:*' use-cache on
zstyle ':completion:*' cache-path "$HOME/.cache/zsh/zcompcache"
for completion_dir in /usr/share/zsh/vendor-completions; do
  [ -d "$completion_dir" ] || continue
  for completion_file in "$completion_dir"/_*(N); do
    if [ ! -r "$completion_file" ]; then
      fpath=("${(@)fpath:#$completion_dir}")
      break
    fi
  done
done
unset completion_dir completion_file
autoload -Uz compinit
compinit -d "$HOME/.cache/zsh/zcompdump"
zstyle ':completion:*' menu select

# Section: Keys
bindkey -e
export KEYTIMEOUT=1
bindkey $'\e[1;5D' backward-word
bindkey $'\e[1;5C' forward-word
bindkey $'\e[5D' backward-word
bindkey $'\e[5C' forward-word
# Home and End vary between terminals and tmux's application cursor mode.
for key in $'\e[H' $'\eOH' $'\e[1~' $'\e[7~'; do
  bindkey "$key" beginning-of-line
done
for key in $'\e[F' $'\eOF' $'\e[4~' $'\e[8~'; do
  bindkey "$key" end-of-line
done
unset key

# Each selection widget starts a region if needed, then runs the matching movement widget.
extend-selection() {
  (( REGION_ACTIVE )) || zle set-mark-command
  zle "${${WIDGET#select-}/character/char}"
}

copy-selected-region() {
  (( REGION_ACTIVE )) || return
  zle copy-region-as-kill

  if ! (( $+commands[dotfiles-clipboard] )); then
    zle -M 'No system clipboard provider found'
    return 1
  fi
  print -rn -- "$CUTBUFFER" | dotfiles-clipboard copy || return

  REGION_ACTIVE=0
  CURSOR=${#BUFFER}
  zle redisplay
}

for widget in select-{backward,forward}-{word,character}; do
  zle -N "$widget" extend-selection
done
unset widget
zle -N copy-selected-region
bindkey $'\e[1;2D' select-backward-character
bindkey $'\e[1;2C' select-forward-character
bindkey $'\e[2D' select-backward-character
bindkey $'\e[2C' select-forward-character
bindkey $'\e[1;6D' select-backward-word
bindkey $'\e[1;6C' select-forward-word
bindkey $'\e[6D' select-backward-word
bindkey $'\e[6C' select-forward-word
bindkey $'\e[99;6u' copy-selected-region

# Aliases shared from Bash, if compatible.
[ -f "$HOME/.bash_aliases" ] && source "$HOME/.bash_aliases"

# Section: ls aliases
case $(uname -s 2>/dev/null) in
  Darwin*)
    # Apple's ls pads every column to the longest name; GNU ls fits each column.
    # The color list repeats Apple's defaults so only the spacing changes.
    if (( $+commands[gls] )); then
      alias ls='LS_COLORS="di=34:ln=35:so=32:pi=33:ex=31:bd=34;46:cd=34;43:su=30;41:sg=30;46:tw=30;42:ow=30;43" gls --color=auto'
    else
      alias ls='ls -G'
    fi
    ;;
  *) alias ls='ls --color=auto' ;;
esac
alias ll="ls -alF"
alias la="ls -la"
alias l="ls -CF"
alias k="kubectl"

# Section: tmux aliases
alias tns="tmux new-session -s"
alias ta="tmux attach"
alias tat="tmux attach -t"

# Ghost suggestions and command highlighting.
ZSH_AUTOSUGGEST_USE_ASYNC=true
ZSH_AUTOSUGGEST_BUFFER_MAX_SIZE=80
ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE="fg=8"
for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
  [[ -r "$HOME/.config/zsh/plugins/$plugin.zsh" ]] && source "$HOME/.config/zsh/plugins/$plugin.zsh"
done
unset plugin

# Section: Prompt
if command -v starship >/dev/null 2>&1; then
  eval "$(starship init zsh)"
fi

# Section: WezTerm shell integration
# Mark prompts and command output (OSC 133) and report the directory (OSC 7) for prompt jumps and new tabs.
# tmux and Herdr inherit WEZTERM_PANE but redraw the screen themselves, so stay quiet there.
if [[ -n $WEZTERM_PANE && -z $TMUX && -z $HERDR_PANE_ID ]]; then
  # Commands slower than this flag their tab (via a user variable) when they finish in the background.
  typeset -gi _wezterm_alert_after=10
  _wezterm_precmd() {
    local exit_status=$?
    if (( ${+_wezterm_command_running} )); then
      printf '\e]133;D;%s\a' "$exit_status"
      if (( SECONDS - _wezterm_command_started >= _wezterm_alert_after )); then
        printf '\e]1337;SetUserVar=dotfiles_command_done=%s\a' "$(printf '%s %s' "$exit_status" "$SECONDS" | base64)"
      fi
    fi
    unset _wezterm_command_running
    printf '\e]7;file://%s%s\e\\' "$HOST" "${PWD// /%20}"
    # Later prompt hooks, including Starship's, still see the command's exit status.
    return $exit_status
  }
  _wezterm_preexec() {
    _wezterm_command_running=1
    _wezterm_command_started=$SECONDS
    printf '\e]133;C\a'
  }
  precmd_functions=(_wezterm_precmd $precmd_functions)
  preexec_functions+=(_wezterm_preexec)
  PROMPT=$'%{\e]133;A\a%}'"$PROMPT"$'%{\e]133;B\a%}'
fi

# Directory jumping (z and zi), initialized after completion setup.
if command -v zoxide >/dev/null 2>&1; then
  eval "$(zoxide init zsh)"
fi
alias python=python3.14
# The following lines have been added by Docker Desktop to enable Docker CLI completions.
fpath=(/Users/dboyza/.docker/completions $fpath)
autoload -Uz compinit
(( ${+_comps[docker]} )) || compinit
# End of Docker CLI completions
