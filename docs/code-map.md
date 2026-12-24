# Code map and editing guide

Read the relevant section of the root [AGENTS.md](../AGENTS.md), then start with the file that owns the behavior.
Handwritten source files use a short purpose comment and `Section:` labels at responsibility boundaries.
Each explanation stays within two lines; longer rationale belongs in the component guide.
Tiny files and configuration tables use their existing structure instead of artificial sections.

## Find the owner

| Change | Entry points | Relevant checks |
| --- | --- | --- |
| Setup order, preflight, backup, activation | `bootstrap.sh`, `scripts/lib/bootstrap-{common,linux,macos}.sh` | `tests/bootstrap-latest.sh` |
| Platforms, package ownership, managed home paths | `flake.nix`, `nix/{home,homebrew,darwin}.nix` | `tests/nix-evaluation.sh`, `tests/live-config.sh`, `./bootstrap.sh --check` |
| Missing macOS desktop apps | `nix/macos-apps.json`, `scripts/install-macos-apps.py` | `tests/macos-apps.py` |
| Tool downloads, verification, updates, launch | `scripts/managed-tools.json`, `scripts/dotfiles-tool.mjs`, thin per-tool launchers | `tests/tool-{native,updates}.test.mjs` |
| Windows host installation | `scripts/install-windows-{fonts,tools,wezterm}.ps1` | `tests/windows.ps1` on PowerShell |
| Activity-only sleep protection | `scripts/adrafinil-agent-poll.py` | `tests/adrafinil-agent-poll.py`, `tests/adrafinil-agent-poll-e2e.py` |
| Terminal appearance, keys, window sizing | `wezterm/.wezterm.lua`, `wezterm/config/{appearance,keys,geometry,platform}.lua` | `tests/compatibility.sh`, `tests/check-verdicts.sh` |
| Floating tabs and native fallback | `wezterm/config/{tabs,protocol}.lua`, `wezterm/floating-tabs/{main.swift,windows.cs}` | `tests/wezterm-floating-tabs.sh`, Windows `.ps1` counterpart |
| Editor settings, mappings, plugins | `nvim/init.lua`, `nvim/lua/config/`, `nvim/lua/plugins/` | `tests/compatibility.sh`, `tests/keyboard-routing.py` |
| Clipboard selection and UTF-8 transport | `scripts/dotfiles-clipboard`, `scripts/win-{copy,paste}` | `tests/clipboard.sh`, `tests/wsl-clipboard.sh` |
| Shell, prompt, multiplexers | `zsh/`, `starship/starship.toml`, `tmux/.tmux.conf`, `herdr/*.toml` | `tests/compatibility.sh`, `tests/tmux-plugins.sh`, `tests/keyboard-routing.py` |
| Reviewr installation | `scripts/install-herdr-plugins.mjs`, `herdr/reviewr.toml` | `tests/herdr-plugins.test.mjs`, `tests/bootstrap-latest.sh` |
| Active Pi settings | `pi/settings.json`, `pi/DEFAULTS.md` | Launch Pi and review the settings it writes |
| Claude Code status line | `claude/statusline.sh`, linked to `~/.claude/statusline.sh` | `tests/claude-statusline.sh` |
| Agent instructions and authored skills | Root `AGENTS.md` for this repo; `agents/global/AGENTS.md` for shared policy; `agents/skills/` for skills | Review deployed links and the skill's own instructions |
| Test selection and pass/fail reporting | `tests/run.py`, `tests/run-lua.lua`, `scripts/lib/check-wezterm.lua` | `tests/check-runner.py`, `tests/check-verdicts.sh` |

The [terminal guide](../wezterm/README.md) documents module boundaries and the shared bridge protocol.
Use the [keyboard guide](keybindings.md) for changes that cross application layers and the [operations guide](operations.md) for activation and recovery.
Configuration edits normally take effect on application reload; changed Nix declarations or checkout paths require activation.

## Data files without comments

JSON stays valid JSON, with editing guidance here instead of invented comment fields.

| File | Fields and editing contract |
| --- | --- |
| `scripts/managed-tools.json` | Launcher-name keys with optional `github` release owner/repository; empty objects select publisher-specific discovery; adding a tool also requires its thin launcher and release logic. |
| `nix/macos-apps.json` | `bundle` and `id` identify apps; select a `cask`, `app_store_id`, or direct `url` with `sha256`; direct sources may add `minimum_macos`, `source_directory`, and `build`; preserve install-only behavior and run installer tests. |
| `tests/fixtures/floating-tabs.json` | Named snapshot/request inputs and expected validity; update consumers together and run the Lua, Swift, and native Windows checks. |
| `pi/settings.json` | Runtime preferences for theme, provider/model, thinking level, and packages; review Pi-written changes before committing and exclude credentials and sessions. |

## Generated and externally managed files

Preserve these outputs and edit their inputs or use their owning tool.

| Output | Owner and update path |
| --- | --- |
| `flake.lock` | Nix, from `flake.nix`; normal bootstrap updates it, while `--check` retains the pinned inputs. |
| `nvim/lazy-lock.json` | Lazy, from plugin declarations; use `:Lazy update` and review the resulting revisions. |
| Installed Windows loaders and launcher shims | The tracked PowerShell installers; edit those installers and regenerate the installed files. |

Preserve bundled license and attribution notices.

## Verification workflow

Run `./tests/run.sh` to check the configuration.
Add `--strict` when missing prerequisites should fail the run.
The runner distinguishes passed, failed, skipped, and unavailable checks; platform simulation does not establish native runtime coverage.
Run `bash tests/wezterm-floating-tabs.sh --e2e` in a macOS desktop session to measure the bridge in disposable GUI windows, including reloads.
On native Windows, run `powershell -NoProfile -File tests/windows.ps1` to exercise the Windows installers and companion path.
