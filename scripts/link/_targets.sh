#!/usr/bin/env bash
# Single source of truth for what both linkers link:
#   1. TARGET_NAMES + target_dir() - the link target map
#      (logical name -> destination root).
#   2. The source repos: EXTRA_REPO_DIRS, linked alongside this one on Linux
#      and macOS, and WINDOWS_REPO_DIRS, the only ones linked on Windows.
# Sourced by link-files.sh and link-dirs.sh; _link_lib.sh walks the source
# trees (file-links/ and dir-links/ plus their OS-scoped .linux/.darwin/.windows
# siblings) in every repo and links <target>/<rel> to
# $(target_dir <target>)/<rel>.
#
# Deliberately NOT a `declare -A` associative array: macOS ships bash 3.2
# (the last GPLv2 release, frozen in 2007), which has no associative arrays,
# and the linkers must work on a fresh Mac before Homebrew can provide a
# newer bash. A name array plus a case lookup is the bash-3.2-portable
# equivalent, with deterministic iteration order as a bonus.
#
# Add a target = one entry in TARGET_NAMES + one case arm in target_dir().
# Values must be absolute paths; the preflight rejects relative ones.

TARGET_NAMES=(home config claude codex agents)

target_dir() {
  case "$1" in
    home)   echo "$HOME" ;;
    config) echo "$HOME/.config" ;;
    # Claude Code config; sources may live in a private repo (see EXTRA_REPO_DIRS)
    claude) echo "$HOME/.claude" ;;
    # Codex CLI (global AGENTS.md, hooks.json); sources in the private repo.
    # config.toml is a regular file, merged from codex/config.overrides.toml by
    # ~/agents/tools/setup
    codex)  echo "$HOME/.codex" ;;
    # Agent-Skills-standard shared location (~/.agents/skills), read by Codex
    # and other AGENTS.md-standard harnesses; sources in the private repo
    agents) echo "$HOME/.agents" ;;
    *)
      echo "target_dir: unknown target '$1'" >&2
      return 1
      ;;
  esac
}

# Extra repos with the same file-links/ + dir-links/ layout, linked together
# with this one on Linux and macOS. A repo that is not cloned is reported and
# skipped, so a public fork without these repos, or a machine that has not
# cloned a private repo yet, links what it has.
#
# To add another private/work repo: clone it, give it file-links/<target>/
# and/or dir-links/<target>/ subtrees, and add its absolute path below.
EXTRA_REPO_DIRS=(
  "$HOME/dotfiles-private"
)

# Windows (Git Bash, via scripts/apply-windows.ps1) links only these repos and
# not this one: its common trees hold Unix shell configs (.gitconfig, zsh,
# tmux) that mean nothing on Windows. Windows-only content therefore goes into
# file-links.windows/ or dir-links.windows/ of one of these repos. If none of
# them is cloned there is nothing to link, and the linkers fail.
WINDOWS_REPO_DIRS=(
  "$HOME/dotfiles-private"
)
