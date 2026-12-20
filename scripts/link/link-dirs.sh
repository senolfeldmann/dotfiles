#!/usr/bin/env bash
# Symlink whole directories from dir-links/<target>/<dirname> to
# $(target_dir <target>)/<dirname>. For destinations dedicated to user-curated
# content where Claude Code or another tool may write new files into the
# directory and we want them to land in the dotfiles repo automatically.
# For individual files in mixed directories, see link-files.sh. How a run
# works is described in _link_lib.sh.
#
# A real directory at a destination is moved to a backup name as a whole. The
# output line records every backup, so its contents can be merged back into
# the linked source by hand.
set -euo pipefail

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"

# shellcheck source=_targets.sh
source "$SCRIPT_DIR/_targets.sh"
# shellcheck source=_link_lib.sh
source "$SCRIPT_DIR/_link_lib.sh"

link_main d "$(dirname "$(dirname "$SCRIPT_DIR")")" ${@+"$@"}
