#!/usr/bin/env bash
# Runs the setup steps of the extra repos (EXTRA_REPO_DIRS in link/_targets.sh):
# every non-underscore *.sh in <repo>/setup/, in name order. A private repo keeps
# its machine- or person-specific steps there, the same way it keeps link
# sources in file-links/ and dir-links/. Missing repos or setup/ folders are
# skipped. The steps follow this repo's script rules (idempotent, own guards);
# a step that fails stops apply.sh like any other step.
#
# Keep this file bash-3.2 compatible (macOS /bin/bash).
set -e

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
# shellcheck source=link/_targets.sh
source "$SCRIPT_DIR/link/_targets.sh"

for repo in ${EXTRA_REPO_DIRS[@]+"${EXTRA_REPO_DIRS[@]}"}; do
  [[ -d "$repo/setup" ]] || continue
  for step in "$repo"/setup/[^_]*.sh; do
    [[ -f "$step" ]] || continue
    echo "[setup-extra-repos] $step"
    "$step"
  done
done
