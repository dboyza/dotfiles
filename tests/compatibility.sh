#!/usr/bin/env bash
# Validate available configuration runtimes and report missing platform prerequisites explicitly.

set -Eeuo pipefail

export DOTFILES_TEST_REPO
repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DOTFILES_TEST_REPO=$repo_dir
# shellcheck source=scripts/lib/wezterm.sh
source "$repo_dir/scripts/lib/wezterm.sh"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-compatibility.XXXXXX")
cleanup() {
  local status=$?
  rm -rf "$test_dir"
  exit "$status"
}
trap cleanup EXIT

# Section: Shell syntax and formatting
cd "$repo_dir"
shell_scripts=()
while IFS= read -r script; do
  bash -n "$script"
  shell_scripts+=("$script")
done < <(rg --files -g '*.sh' -g 'scripts/dotfiles-clipboard' -g 'scripts/win-*')
if command -v shellcheck >/dev/null 2>&1; then shellcheck "${shell_scripts[@]}"; fi
if command -v shfmt >/dev/null 2>&1; then shfmt -d -i 2 -ci "${shell_scripts[@]}"; fi

# Section: Shell initialization and managed PATH
if [[ $(uname -s) == Darwin ]]; then
  # shellcheck source=scripts/lib/bootstrap-macos.sh
  source "$repo_dir/scripts/lib/bootstrap-macos.sh"
  homebrew_binary=$(find_homebrew || true)
  if [[ -n "$homebrew_binary" ]]; then
    mkdir -p "$test_dir/home"
    detected_homebrew=$(
      HOME="$test_dir/home" PATH=/usr/bin:/bin TERM=xterm-256color \
        zsh -dfc 'source "$1"; command -v brew' zsh "$repo_dir/zsh/.zshrc"
    )
    # Managed launchers must win even while old Brew installations remain.
    mkdir -p "$test_dir/home/.local/bin"
    while IFS= read -r tool; do
      printf '#!/bin/sh\nexit 99\n' >"$test_dir/home/.local/bin/$tool"
      chmod +x "$test_dir/home/.local/bin/$tool"
      detected_tool=$(
        HOME="$test_dir/home" PATH=/usr/bin:/bin TERM=xterm-256color \
          zsh -dfc 'source "$1"; command -v "$2"' zsh "$repo_dir/zsh/.zshrc" "$tool"
      )
      [[ "$detected_tool" == "$test_dir/home/.local/bin/$tool" ]] || exit 1
    done < <(python3 -c 'import json,sys; print("\n".join(json.load(open(sys.argv[1]))))' "$repo_dir/scripts/managed-tools.json")
    if [[ "$detected_homebrew" != "$homebrew_binary" ]]; then
      printf 'compatibility test: zsh did not initialize Homebrew from %s\n' "$homebrew_binary" >&2
      exit 1
    fi
  fi
fi

if command -v zsh >/dev/null 2>&1; then
  zsh_home="$test_dir/zsh-home"
  mkdir -p "$zsh_home/.config/zsh/plugins"
  printf 'typeset -g DOTFILES_AUTOSUGGESTIONS_LOADED=1\n' \
    >"$zsh_home/.config/zsh/plugins/zsh-autosuggestions.zsh"
  autosuggestions_loaded=$(
    HOME="$zsh_home" PATH=/usr/bin:/bin TERM=xterm-256color \
      zsh -dfc 'source "$1"; print -r -- "${DOTFILES_AUTOSUGGESTIONS_LOADED:-0}"' \
      zsh "$repo_dir/zsh/.zshrc"
  )
  if [[ "$autosuggestions_loaded" != 1 ]]; then
    printf 'compatibility test: zsh did not load ghost suggestions from the managed plugin path\n' >&2
    exit 1
  fi
fi

# Section: Shared palette
python3 "$repo_dir/scripts/sync-palette.py" --check

# Section: JSON data and WezTerm configuration
if command -v jq >/dev/null 2>&1; then
  while IFS= read -r json_file; do
    jq empty "$repo_dir/$json_file"
  done < <(cd "$repo_dir" && rg --files -g '*.json')
fi

wezterm_command=$(find_wezterm_gui || true)

if [[ -n "$wezterm_command" ]]; then
  check_wezterm_config "$repo_dir/wezterm/.wezterm.lua" >/dev/null
  check_wezterm_config "$repo_dir/tests/wezterm-tabs.lua" >/dev/null
fi

# Section: Editor and key routing
if command -v nvim >/dev/null 2>&1; then
  NVIM_LOG_FILE="$test_dir/wezterm-keys.log" \
    nvim --headless -u NONE -i NONE -l "$repo_dir/tests/run-lua.lua" "$repo_dir/tests/wezterm-keys.lua" "$repo_dir/wezterm/.wezterm.lua"

  NVIM_LOG_FILE="$test_dir/wezterm-nvim.log" \
    nvim --headless -u NONE -l "$repo_dir/tests/run-lua.lua" "$repo_dir/tests/wezterm-launch-size.lua" "$repo_dir/wezterm/.wezterm.lua"

  (
    export DOTFILES_NVIM_CORE_ONLY=1
    export XDG_CACHE_HOME="$test_dir/cache"
    export XDG_CONFIG_HOME="$test_dir/config"
    export XDG_DATA_HOME="$test_dir/data"
    export XDG_STATE_HOME="$test_dir/state"
    # Neovim finds the shared palette through its linked configuration directory.
    mkdir -p "$XDG_CONFIG_HOME"
    ln -s "$repo_dir/nvim" "$XDG_CONFIG_HOME/nvim"
    nvim --headless -u "$repo_dir/nvim/init.lua" -l "$repo_dir/tests/run-lua.lua" "$repo_dir/tests/nvim-core.lua"
    nvim --headless -u "$repo_dir/nvim/init.lua" -l "$repo_dir/tests/run-lua.lua" "$repo_dir/tests/nvim-buffers.lua"
    nvim --headless -u "$repo_dir/nvim/init.lua" -l "$repo_dir/tests/run-lua.lua" "$repo_dir/tests/nvim-project.lua"
    nvim --headless -u "$repo_dir/nvim/init.lua" -i NONE -l "$repo_dir/tests/run-lua.lua" "$repo_dir/tests/nvim-files.lua"
  )
fi

if command -v herdr >/dev/null 2>&1; then
  DOTFILES_TOOL_UPDATE=0 HERDR_CONFIG_PATH="$repo_dir/herdr/config.toml" herdr config check
fi

if command -v pwsh >/dev/null 2>&1; then
  pwsh -NoLogo -NoProfile -NonInteractive -File "$repo_dir/tests/windows.ps1"
fi

# Section: Explicit coverage gaps
for dependency in shellcheck shfmt zsh jq nvim herdr pwsh; do
  if ! command -v "$dependency" >/dev/null 2>&1; then
    printf 'UNAVAILABLE: compatibility requires %s for its associated checks\n' "$dependency"
  fi
done
if [[ -z "$wezterm_command" ]]; then
  printf 'UNAVAILABLE: WezTerm configuration checks require wezterm-gui\n'
fi
printf 'Available configuration compatibility checks passed\n'
