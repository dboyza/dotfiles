#!/usr/bin/env bash
# Download and build WezTerm Custom on a Mac that does not have it; existing installs are left alone.
set -Eeuo pipefail

app="$HOME/Applications/WezTerm Custom.app"
repository=dboyza/wezterm-floating
checkout="$HOME/code/wezterm-floating"

if [[ -d $app ]]; then
  printf 'Skipping WezTerm Custom: already installed at %s\n' "$app"
  exit 0
fi

# Section: Source from the private repository
if [[ ! -e $checkout ]]; then
  # A new Mac is not signed in to GitHub yet; ask only when someone is there to answer.
  if ! gh auth status >/dev/null 2>&1 && [[ -t 0 && -t 1 ]]; then
    printf 'WezTerm Custom is in a private GitHub repository. Sign in to download it.\n'
    gh auth login --hostname github.com --web || true
  fi
  mkdir -p "$(dirname "$checkout")"
  if ! gh repo clone "$repository" "$checkout"; then
    printf 'Could not download WezTerm Custom.\n' >&2
    printf 'Run gh auth login with an account that can read %s, then rerun ./bootstrap.sh.\n' "$repository" >&2
    printf 'Without access, install the regular WezTerm: brew install --cask wezterm@nightly\n' >&2
    exit 1
  fi
fi

# Section: Build, test, sign, and install
printf 'Building WezTerm Custom; this takes a few minutes.\n'
"$checkout/floating-tabs/package.sh"
