#!/usr/bin/env bash
# Exercise bootstrap ordering, preflight failures, backups, and check-only behavior with isolated commands.

set -Eeuo pipefail

# Section: Disposable environment and fake commands
repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
real_grep=$(type -P grep)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-bootstrap-test.XXXXXX")
cleanup() {
  local status=$?
  rm -rf "$test_dir"
  exit "$status"
}
trap cleanup EXIT

fake_bin="$test_dir/bin"
fake_home="$test_dir/home"
generation="$test_dir/generation"
mkdir -p "$fake_bin" "$fake_home" "$generation"

# A small evaluated Home Manager fixture, deliberately independent of the real package list.
cat >"$test_dir/targets" <<'EOF'
.zshrc
.tmux.conf
.wezterm.lua
.config/opencode/AGENTS.md
.config/example app/config
EOF
export BOOTSTRAP_TEST_TARGETS="$test_dir/targets"

cat >"$fake_bin/nix" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$BOOTSTRAP_TEST_NIX_LOG"
if [[ " $* " == *" build "* ]]; then
  printf '%s\n' "$BOOTSTRAP_TEST_GENERATION"
elif [[ " $* " == *" run "* ]]; then
  if [[ ${BOOTSTRAP_TEST_OS:-Linux} == Darwin ]]; then
    if [[ "$HOME" != "$BOOTSTRAP_TEST_ROOT_HOME" || "$DOTFILES_HOME" != "$BOOTSTRAP_TEST_USER_HOME" ]]; then
      printf 'bootstrap test: elevated Nix must use root HOME and preserve DOTFILES_HOME\n' >&2
      exit 1
    fi
  fi
  env HOME="$DOTFILES_HOME" "$BOOTSTRAP_TEST_GENERATION/activate"
elif [[ " $* " == *" eval "* ]]; then
  if [[ ${BOOTSTRAP_TEST_FAIL_INVENTORY:-0} == 1 ]]; then
    exit 1
  fi
  cat "$BOOTSTRAP_TEST_TARGETS"
fi
EOF

cat >"$fake_bin/uname" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -s) printf '%s\n' "${BOOTSTRAP_TEST_OS:-Linux}" ;;
  -m) printf 'x86_64\n' ;;
  *) printf '%s\n' "${BOOTSTRAP_TEST_OS:-Linux}" ;;
esac
EOF

cat >"$fake_bin/grep" <<'EOF'
#!/usr/bin/env bash
if [[ " $* " == *"microsoft /proc/sys/kernel/osrelease"* ]]; then
  [[ ${BOOTSTRAP_TEST_WSL:-0} == 1 ]]
  exit
fi
exec "$BOOTSTRAP_TEST_GREP" "$@"
EOF

cat >"$fake_bin/getent" <<'EOF'
#!/usr/bin/env bash
printf 'test:x:1000:1000:test:/tmp:/usr/bin/zsh\n'
EOF

cat >"$generation/activate" <<'EOF'
#!/usr/bin/env bash
touch "$BOOTSTRAP_TEST_ACTIVATED"

while IFS= read -r target; do
  [[ "$target" != "${BOOTSTRAP_TEST_UNLINKED:-}" ]] || continue
  target="$HOME/$target"
  mkdir -p "$(dirname "$target")"
  ln -sfn "/nix/store/bootstrap-test-$(basename "$target")" "$target"
done <"$BOOTSTRAP_TEST_TARGETS"
EOF

cat >"$fake_bin/sudo" <<'EOF'
#!/usr/bin/env bash
if [[ ${1:-} == -H ]]; then
  export HOME="$BOOTSTRAP_TEST_ROOT_HOME"
  shift
fi
exec "$@"
EOF

cat >"$fake_bin/tmux" <<'EOF'
#!/usr/bin/env bash
if [[ " $* " == *" show-options -gv prefix "* ]]; then
  printf 'C-g\n'
elif [[ " $* " == *" list-keys -T prefix C-a "* ]]; then
  exit 1
fi
EOF

cat >"$fake_bin/PlistBuddy" <<'EOF'
#!/usr/bin/env bash
printf 'false\n'
EOF

cat >"$fake_bin/node" <<'EOF'
#!/usr/bin/env bash
if [[ "$#" == 1 && "$1" == "$DOTFILES_REPO/scripts/install-herdr-plugins.mjs" ]]; then
  test -e "$BOOTSTRAP_TEST_ACTIVATED" || exit 1
  touch "$BOOTSTRAP_TEST_REVIEWR"
  exit 0
fi
if [[ "$#" != 2 || "$1" != --check || "$2" != "$DOTFILES_REPO/scripts/dotfiles-tool.mjs" ]]; then
  printf 'bootstrap test: unexpected Node command\n' >&2
  exit 1
fi
EOF

# Record login-shell changes so a Linux host's packages and accounts stay untouched.
cat >"$fake_bin/apt-get" <<'EOF'
#!/usr/bin/env bash
printf '%s %s\n' "${0##*/}" "$*" >>"$BOOTSTRAP_TEST_HOST_LOG"
EOF
cp "$fake_bin/apt-get" "$fake_bin/usermod"
cat >"$fake_bin/getent" <<'EOF'
#!/usr/bin/env bash
printf 'test:x:1000:1000::/home/test:/bin/bash\n'
EOF

cat >"$fake_bin/noop" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

cat >"$fake_bin/curl" <<'EOF'
#!/usr/bin/env bash
output=
while (($#)); do
  if [[ "$1" == -o ]]; then
    output=$2
    shift 2
  else
    shift
  fi
done

cat >"$output" <<'INSTALLER'
#!/usr/bin/env bash
if [[ -n "${NONINTERACTIVE:-}" ]]; then
  printf 'homebrew test: installer unexpectedly ran non-interactively\n' >&2
  exit 1
fi
touch "$BOOTSTRAP_TEST_HOMEBREW_INSTALLED"
ln -s "$BOOTSTRAP_TEST_NOOP" "$BOOTSTRAP_HOMEBREW"
INSTALLER
EOF

cat >"$fake_bin/wezterm-gui" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'passed\n' >"${DOTFILES_WEZTERM_CHECK_RESULT:?}"
EOF

# Stand in for the private WezTerm Custom download, whose build only creates the app here.
cat >"$fake_bin/gh" <<'EOF'
#!/usr/bin/env bash
[[ "$1 $2" == "repo clone" ]] || exit 0
printf '%s\n' "$3" >>"$BOOTSTRAP_TEST_CLONES"
[[ ${BOOTSTRAP_TEST_FAIL_CLONE:-0} == 0 ]] || exit 1
test -e "$BOOTSTRAP_TEST_REVIEWR" || exit 1
mkdir -p "$4/floating-tabs"
printf '#!/bin/sh\nmkdir -p "$HOME/Applications/WezTerm Custom.app"\n' >"$4/floating-tabs/package.sh"
chmod +x "$4/floating-tabs/package.sh"
EOF
export BOOTSTRAP_TEST_CLONES="$test_dir/clones"
chmod +x "$fake_bin"/* "$generation/activate"

for command_name in brew claude codex herdr jq kubectl nvim opencode pre-commit starship terraform uv wezterm xcode-select; do
  ln -s "$fake_bin/noop" "$fake_bin/$command_name"
done

# Section: Fixture wiring and preserved user data
export BOOTSTRAP_TEST_ACTIVATED="$test_dir/activated"
export BOOTSTRAP_TEST_REVIEWR="$test_dir/reviewr-installed"
export BOOTSTRAP_TEST_GENERATION="$generation"
export BOOTSTRAP_TEST_GREP="$real_grep"
export BOOTSTRAP_TEST_HOST_LOG="$test_dir/host.log"
export BOOTSTRAP_TEST_HOMEBREW_INSTALLED="$test_dir/homebrew-installed"
export BOOTSTRAP_TEST_NOOP="$fake_bin/noop"
export BOOTSTRAP_TEST_NIX_LOG="$test_dir/nix.log"
export BOOTSTRAP_HOMEBREW="$fake_bin/brew"
export BOOTSTRAP_PLISTBUDDY="$fake_bin/PlistBuddy"
export HOME="$fake_home"
export BOOTSTRAP_TEST_USER_HOME="$fake_home"
export BOOTSTRAP_TEST_ROOT_HOME="$test_dir/root"
export PATH="$fake_bin:$PATH"
export USER=test

mkdir -p "$HOME/.config/opencode"
printf 'keep this file\n' >"$HOME/.config/opencode/custom.md"
printf 'original instructions\n' >"$HOME/.config/opencode/AGENTS.md"
mkdir -p "$HOME/.config/example app"
printf 'original example\n' >"$HOME/.config/example app/config"

# Section: Failed inventory and normal activation
if BOOTSTRAP_TEST_FAIL_INVENTORY=1 "$repo_dir/bootstrap.sh" >/dev/null 2>&1; then
  printf 'bootstrap test: activation accepted a failed inventory evaluation\n' >&2
  exit 1
fi
test ! -e "$BOOTSTRAP_TEST_ACTIVATED"
test ! -L "$HOME/.config/opencode/AGENTS.md"
grep -Fq 'original example' "$HOME/.config/example app/config"

"$repo_dir/bootstrap.sh" >/dev/null

grep -Fq 'flake update --flake' "$BOOTSTRAP_TEST_NIX_LOG"
grep -Fq 'flake check path:' "$BOOTSTRAP_TEST_NIX_LOG"
if grep -Fq -- '--all-systems' "$BOOTSTRAP_TEST_NIX_LOG"; then
  printf 'bootstrap test: flake check evaluated systems other than the host\n' >&2
  exit 1
fi
test -e "$BOOTSTRAP_TEST_ACTIVATED"
test -e "$BOOTSTRAP_TEST_REVIEWR"
grep -Fq 'keep this file' "$HOME/.config/opencode/custom.md"
grep -Fq 'original instructions' "$HOME"/.config/opencode/AGENTS.md.backup.*
test -L "$HOME/.config/opencode/AGENTS.md"
test -L "$HOME/.config/example app/config"
grep -Fq 'original example' "$HOME/.config/example app/"config.backup.*
grep -Fq 'homeConfigurations.linux-x86_64.config.home.file' "$BOOTSTRAP_TEST_NIX_LOG"
grep -Fxq 'usermod --shell /usr/bin/zsh test' "$BOOTSTRAP_TEST_HOST_LOG"

# Verification must fail when activation leaves a managed file unlinked.
rm "$HOME/.zshrc"
if BOOTSTRAP_TEST_UNLINKED=.zshrc "$repo_dir/bootstrap.sh" >"$test_dir/output" 2>&1; then
  printf 'bootstrap test: a missing managed link passed verification\n' >&2
  exit 1
fi
grep -Fq "expected managed link is missing: $HOME/.zshrc" "$test_dir/output"

rm -f "$BOOTSTRAP_TEST_ACTIVATED" "$BOOTSTRAP_TEST_NIX_LOG" "$BOOTSTRAP_TEST_REVIEWR"
# Section: Non-mutating check mode
"$repo_dir/bootstrap.sh" --check >/dev/null

if grep -Fq 'flake update --flake' "$BOOTSTRAP_TEST_NIX_LOG"; then
  printf 'bootstrap test: --check unexpectedly updated the flake\n' >&2
  exit 1
fi
grep -Fq 'flake check path:' "$BOOTSTRAP_TEST_NIX_LOG"
test ! -e "$BOOTSTRAP_TEST_ACTIVATED"
test ! -e "$BOOTSTRAP_TEST_REVIEWR"

# Section: WSL host integration
export BOOTSTRAP_TEST_WSL=1
if ! command -v powershell.exe >/dev/null 2>&1; then
  rm -f "$BOOTSTRAP_TEST_NIX_LOG"
  if "$repo_dir/bootstrap.sh" >/dev/null 2>&1; then
    printf 'bootstrap test: WSL preflight accepted missing Windows interoperability\n' >&2
    exit 1
  fi
  test ! -e "$BOOTSTRAP_TEST_NIX_LOG"
fi
cat >"$fake_bin/wslpath" <<'EOF'
#!/usr/bin/env bash
printf 'win:%s\n' "$2"
EOF
cat >"$fake_bin/powershell.exe" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$BOOTSTRAP_TEST_HOST_LOG"
EOF
chmod +x "$fake_bin/wslpath" "$fake_bin/powershell.exe"
rm -f "$BOOTSTRAP_TEST_HOST_LOG"
"$repo_dir/bootstrap.sh" >/dev/null
powershell_options='-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File'
grep -Fxq -- "$powershell_options win:$repo_dir/scripts/install-windows-fonts.ps1 -Source win:$generation/share/fonts -Filter JetBrainsMonoNerdFont-*.ttf" "$BOOTSTRAP_TEST_HOST_LOG"
grep -Fxq -- "$powershell_options win:$repo_dir/scripts/install-windows-wezterm.ps1 -Source win:$repo_dir/wezterm/.wezterm.lua" "$BOOTSTRAP_TEST_HOST_LOG"
unset BOOTSTRAP_TEST_WSL

# Section: macOS prerequisites and shell-file preservation
fake_etc="$test_dir/etc"
mkdir -p "$fake_etc/static"
printf 'existing bash config\n' >"$fake_etc/bashrc"
printf 'existing zsh config\n' >"$fake_etc/zshrc"
export BOOTSTRAP_DARWIN_ETC_DIR="$fake_etc"
export BOOTSTRAP_APP_PYTHON="$fake_bin/noop"
export BOOTSTRAP_TEST_OS=Darwin

rm -f "$BOOTSTRAP_TEST_NIX_LOG"
export BOOTSTRAP_XCODE_SELECT="$fake_bin/missing-xcode-select"
if "$repo_dir/bootstrap.sh" >/dev/null 2>&1; then
  printf 'bootstrap test: macOS preflight accepted missing Command Line Tools\n' >&2
  exit 1
fi
if [[ -e "$BOOTSTRAP_TEST_NIX_LOG" ]]; then
  printf 'bootstrap test: macOS preflight changed Nix state before failing\n' >&2
  exit 1
fi
unset BOOTSTRAP_XCODE_SELECT

if [[ -e "$BOOTSTRAP_TEST_CLONES" ]]; then
  printf 'bootstrap test: only macOS builds WezTerm Custom\n' >&2
  exit 1
fi
rm "$fake_bin/brew"
"$repo_dir/bootstrap.sh" >/dev/null
test -d "$fake_home/Applications/WezTerm Custom.app"
test -e "$BOOTSTRAP_TEST_HOMEBREW_INSTALLED"
test -x "$fake_bin/brew"

test ! -e "$fake_etc/bashrc"
test ! -e "$fake_etc/zshrc"
grep -Fq 'existing bash config' "$fake_etc/bashrc.before-nix-darwin"
grep -Fq 'existing zsh config' "$fake_etc/zshrc.before-nix-darwin"
grep -Fq 'run path:' "$BOOTSTRAP_TEST_NIX_LOG"
grep -Fq 'darwinConfigurations.macos-x86_64.config.home-manager.users."test".home.file' "$BOOTSTRAP_TEST_NIX_LOG"

ln -s "$fake_etc/static/bashrc" "$fake_etc/bashrc"
printf 'second zsh config\n' >"$fake_etc/zshrc"
"$repo_dir/bootstrap.sh" >/dev/null

test "$(readlink "$fake_etc/bashrc")" = "$fake_etc/static/bashrc"
test -e "$fake_etc/zshrc.before-nix-darwin"
grep -Fq 'second zsh config' "$fake_etc"/zshrc.before-nix-darwin.*
# The second run must keep the installed app without downloading anything.
test "$(wc -l <"$BOOTSTRAP_TEST_CLONES")" -eq 1

# Section: WezTerm Custom without repository access
rm -rf "$fake_home/Applications/WezTerm Custom.app" "$fake_home/code"
export BOOTSTRAP_TEST_FAIL_CLONE=1
output=$("$repo_dir/bootstrap.sh" 2>&1)
grep -Fq 'keeping the WezTerm already on this Mac' <<<"$output"
rm "$fake_bin/wezterm-gui" "$fake_bin/wezterm"
ln -s "$fake_bin/noop" "$fake_bin/rg"
export BOOTSTRAP_APPLICATIONS_DIR="$test_dir/applications"
if output=$(PATH="$fake_bin:/usr/bin:/bin:/usr/sbin:/sbin" "$repo_dir/bootstrap.sh" 2>&1); then
  printf 'bootstrap test: a Mac without any WezTerm must not finish successfully\n' >&2
  exit 1
fi
grep -Fq 'everything else is set up, but WezTerm is missing' <<<"$output"
grep -Fq 'gh auth login' <<<"$output"

printf 'bootstrap update, Linux, WSL, and macOS behavior passed\n'
