#!/usr/bin/env bash
# Symlink individual files from file-links/<target>/<rel> to
# $(target_dir <target>)/<rel>. For files that share a destination directory
# with other unmanaged files (e.g. ~/.zshrc next to OS-managed dotfiles).
# For whole-directory takeovers, see link-dirs.sh. How a run works is
# described in _link_lib.sh.
set -euo pipefail

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"

# shellcheck source=_targets.sh
source "$SCRIPT_DIR/_targets.sh"
# shellcheck source=_link_lib.sh
source "$SCRIPT_DIR/_link_lib.sh"

link_main f "$(dirname "$(dirname "$SCRIPT_DIR")")" ${@+"$@"}
