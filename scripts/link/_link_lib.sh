#!/usr/bin/env bash
# The linker behind link-dirs.sh and link-files.sh. Sourced, not invoked;
# both only call link_main with their kind. Assumes `set -euo pipefail` and an
# already sourced _targets.sh.
#
# A run has four steps, and only the third one changes anything:
#   1. plan       every entry of every active tree, both kinds
#   2. preflight  abort if any entry cannot be linked as planned
#   3. link       the entries of this linker's kind
#   4. verify     every one of them is now a link to its source
# So a problem that can be known beforehand leaves the machine as it was, and
# exit 0 means the links are there (interactively: all but those you chose to
# skip). With --check, either linker only plans and verifies, for both kinds,
# and changes nothing; the agents framework's health check
# (~/agents/tools/setup) relies on that.
#
# Must run on bash 3.2 (macOS): no associative arrays, no mapfile, and empty
# arrays only behind ${a[@]+"${a[@]}"} (they count as unset under `set -u`).

die() {
  printf '%s\n' "$@" >&2
  exit 1
}

# --- Platform ---------------------------------------------------------------

# OS_NAME: linux, darwin, windows or empty; also the suffix of the OS-scoped
# trees. uname -s reads MINGW64_NT-... under Git Bash.
case "$(uname -s)" in
  Linux)  OS_NAME="linux" ;;
  Darwin) OS_NAME="darwin" ;;
  *_NT-*) OS_NAME="windows" ;;
  *)      OS_NAME="" ;;
esac

# Temp paths, removed on every exit, also after an interrupt.
CLEANUP_PATHS=()
cleanup() {
  local p
  for p in ${CLEANUP_PATHS[@]+"${CLEANUP_PATHS[@]}"}; do rm -rf "$p"; done
}
trap cleanup EXIT
trap 'exit 130' INT

# On Windows, `ln -s` silently COPIES when it cannot make a native symlink; a
# copy looks right and never syncs. winsymlinks:nativestrict makes it create a
# real NTFS symlink or fail.
check_windows_home() {
  # -ef compares the folder, not the spelling.
  if [[ ! "$HOME" -ef "$(cygpath -u "$USERPROFILE")" ]]; then
    die "HOME is $(cygpath -w "$HOME"), but the Windows profile is $USERPROFILE." \
        "Nothing was changed. The variable HOME sets it, else HOMEDRIVE and HOMEPATH do:" \
        "unset HOME or make them the profile, then re-run."
  fi
  export MSYS="${MSYS:+$MSYS }winsymlinks:nativestrict"
}

# Whether symlinks are allowed is tried out in $HOME, because the links go to
# that volume.
check_windows_symlinks() {
  local probe
  probe="$(mktemp -d "$HOME/.dotfiles-link-probe.XXXXXX")"
  CLEANUP_PATHS+=("$probe")
  : > "$probe/src"
  if ! ln -s "$probe/src" "$probe/lnk" 2>/dev/null || [[ ! -h "$probe/lnk" ]]; then
    die "Cannot create native symlinks; nothing was changed. Turn on Developer Mode" \
        "(Settings > System > For developers) or run from an elevated shell."
  fi
}

# --- 1. Plan ----------------------------------------------------------------

# Parallel arrays, one slot per entry: "f" (file) or "d" (directory), source and
# destination.
PLAN_KIND=()
PLAN_SRC=()
PLAN_DEST=()

# list_entries <dir> <find expression...>: the matching paths below <dir>, sorted
# and NUL-separated, in the file $LIST. Via files, not a process substitution:
# that would hide a failing find or sort, and the run would silently skip what
# they did not deliver.
LIST=""
list_entries() {
  local dir="$1"; shift
  if [[ -z "$LIST" ]]; then
    LIST="$(mktemp)" || die "Cannot create a temporary file."
    CLEANUP_PATHS+=("$LIST" "$LIST.raw")
  fi
  find "$dir" -mindepth 1 "$@" ! -name .gitkeep ! -name .DS_Store -print0 > "$LIST.raw" \
    && sort -z "$LIST.raw" > "$LIST" || die "Cannot read all of $dir; nothing was changed."
}

SYMLINK_HINT="If git has a symlink there, it was checked out as a text file (core.symlinks=false):
set core.symlinks=true in that repo, delete the file and restore it with git checkout."

# plan_tree <f|d> <tree>: add the entries of one source tree. In a file tree
# every file at any depth is an entry, in a dir tree every first-level one. An
# entry may itself be a symlink inside the repo (dir-links/claude/skills is).
# Anything else in a tree is an error: skipped silently, it would be missing on
# every machine and nobody would know.
plan_tree() {
  local kind="$1" tree="$2" target src_dir entry src name
  list_entries "$tree" -maxdepth 1
  while IFS= read -r -d '' entry; do
    name="${entry##*/}"
    if [[ " ${TARGET_NAMES[*]} " != *" $name "* ]]; then
      die "$entry: '$name' is no link target; nothing was changed." \
          "Targets are listed in $SCRIPT_DIR/_targets.sh. Pull that repo, or add it there."
    fi
    [[ -d "$entry" && ! -h "$entry" ]] || die "$entry is not a real directory; nothing was changed." "$SYMLINK_HINT"
  done < "$LIST"
  for target in "${TARGET_NAMES[@]}"; do
    src_dir="$tree/$target"
    [[ -d "$src_dir" ]] || continue
    if [[ "$kind" == "d" ]]; then
      list_entries "$src_dir" -maxdepth 1
    else
      list_entries "$src_dir" ! -type d
    fi
    while IFS= read -r -d '' entry; do
      src="$entry"
      if [[ "$kind" == "d" ]]; then
        [[ -d "$entry" ]] || die "$entry is not a directory; nothing was changed." \
                                 "Single files belong into file-links/. $SYMLINK_HINT"
        # On Windows a link to a symlink to a directory gets the file type, and
        # only Git Bash can open it. So link to what the symlink points to.
        if [[ "$OS_NAME" == "windows" && -h "$entry" ]]; then src="$(cd -P "$entry" && pwd -P)"; fi
      else
        [[ -f "$entry" ]] || die "$entry is not a file (broken link?); nothing was changed."
      fi
      PLAN_KIND+=("$kind")
      PLAN_SRC+=("$src")
      PLAN_DEST+=("$(target_dir "$target")/${entry#"$src_dir"/}")
    done < "$LIST"
  done
}

# build_plan <this_repo_dir>: plan every active tree of every repo. Unix links
# this repo and EXTRA_REPO_DIRS, Windows only WINDOWS_REPO_DIRS (_targets.sh
# says why). Each repo has a common tree and OS-scoped siblings per kind
# (file-links/, file-links.linux/, ...); only the one for this OS is active.
REPO_DIRS=()
build_plan() {
  local repo_dir kind tree
  local -a candidates
  if [[ "$OS_NAME" == "windows" ]]; then
    candidates=(${WINDOWS_REPO_DIRS[@]+"${WINDOWS_REPO_DIRS[@]}"})
  else
    candidates=("$1" ${EXTRA_REPO_DIRS[@]+"${EXTRA_REPO_DIRS[@]}"})
  fi
  for repo_dir in ${candidates[@]+"${candidates[@]}"}; do
    if [[ ! -d "$repo_dir" ]]; then
      echo "Not cloned, skipping: $repo_dir"
      continue
    fi
    REPO_DIRS+=("$repo_dir")
    for kind in d f; do
      tree="$repo_dir/dir-links"
      if [[ "$kind" == "f" ]]; then tree="$repo_dir/file-links"; fi
      if [[ -d "$tree" ]]; then plan_tree "$kind" "$tree"; fi
      if [[ -n "$OS_NAME" && -d "$tree.$OS_NAME" ]]; then plan_tree "$kind" "$tree.$OS_NAME"; fi
    done
  done
  # A missing private repo is fine as long as another one has something to link.
  (( ${#PLAN_DEST[@]} > 0 )) || die "Nothing to link: no entries in: ${candidates[*]-}"
}

# --- 2. Preflight -----------------------------------------------------------

# Both linkers check the whole plan, so link-dirs.sh does not start changing
# things when link-files.sh is bound to fail.
preflight() {
  local i j n="${#PLAN_DEST[@]}" target val
  for target in "${TARGET_NAMES[@]}"; do
    val="$(target_dir "$target")"
    [[ "$val" == /* ]] || die "Invalid target: $target -> \"$val\" (must be an absolute path)"
  done

  # Two entries for one destination, or one below another's linked directory.
  # O(n^2), but n is small.
  local -a conflicts=()
  for ((i = 0; i < n; i++)); do
    for ((j = i + 1; j < n; j++)); do
      if [[ "${PLAN_DEST[i]}" == "${PLAN_DEST[j]}" ]]; then
        conflicts+=("  ${PLAN_SRC[i]} and ${PLAN_SRC[j]} both go to: ${PLAN_DEST[i]}")
      elif [[ "${PLAN_DEST[j]}" == "${PLAN_DEST[i]}"/* || "${PLAN_DEST[i]}" == "${PLAN_DEST[j]}"/* ]]; then
        conflicts+=("  ${PLAN_SRC[i]} and ${PLAN_SRC[j]}: one destination lies below the other")
      fi
    done
  done
  (( ${#conflicts[@]} == 0 )) || die "The link sources conflict; nothing was changed:" "${conflicts[@]}"

  local repo_dir parent real
  local -a repos=()
  for repo_dir in "${REPO_DIRS[@]}"; do
    real="$(cd -P "$repo_dir" && pwd -P)" || die "Cannot enter $repo_dir; nothing was changed."
    repos+=("$real")
  done
  for ((i = 0; i < n; i++)); do
    # The nearest existing ancestor must be a directory, or the run fails halfway.
    parent="$(dirname "${PLAN_DEST[i]}")"
    while [[ ! -e "$parent" && ! -h "$parent" ]]; do parent="$(dirname "$parent")"; done
    [[ -d "$parent" ]] || die "$parent is a file or a broken link, but ${PLAN_DEST[i]} must go below it." \
                              "Nothing was changed. Move it away, then re-run."
    # And it must not lead into a source repo (say ~/.claude linked as a whole):
    # the linker would replace the sources with links to themselves.
    real="$(cd -P "$parent" && pwd -P)" || die "Cannot enter $parent; nothing was changed."
    for repo_dir in "${repos[@]}"; do
      [[ "$real/" != "$repo_dir"/* ]] || die "$parent leads into a source repo, but ${PLAN_DEST[i]} must go below it." \
                                             "Nothing was changed. Replace that link with a real directory, then re-run."
    done
  done
}

# --- 3. Link ----------------------------------------------------------------

# backup_path <dest>: a free name next to <dest> (.bak, .bak.1, ...), so no
# backup overwrites another.
backup_path() {
  local bak="$1.bak" n=0
  while [[ -e "$bak" || -h "$bak" ]]; do
    n=$((n + 1))
    bak="$1.bak.$n"
  done
  echo "$bak"
}

# is_linked <src> <dest>: dest is a symlink made for exactly this source. The
# text of the link counts, not only where it ends up: a link that reaches the
# source by another route breaks when that route changes.
is_linked() {
  [[ -h "$2" && "$(readlink "$2")" == "$1" && "$2" -ef "$1" ]]
}

# link_entry <src> <dest>: a correct link is left alone, so a re-run never takes
# a working config away, not even for a moment. Returns 1 if the user chose to
# keep what is there.
link_entry() {
  local src="$1" dest="$2" bak
  if is_linked "$src" "$dest"; then
    echo "OK: $dest"
    return 0
  fi
  if [[ -h "$dest" ]]; then
    if [[ "$recreate_links" != "true" ]]; then
      echo "Other link exists: $dest -> $(readlink "$dest") (skipping)"
      return 1
    fi
    echo "Replacing link: $dest (was -> $(readlink "$dest"))"
    rm "$dest" || die "Cannot remove the link $dest."
  elif [[ -e "$dest" ]]; then
    if [[ "$skip_existing" == "true" ]]; then
      echo "Exists: $dest (skipping)"
      return 1
    fi
    bak="$(backup_path "$dest")"
    echo "Exists: $dest (backing up to $bak)"
    mv "$dest" "$bak" || die "Cannot move $dest away; it was left as it is."
  fi
  echo "Linking: $src -> $dest"
  # -n: never follow a link at dest and put the new one inside the source.
  mkdir -p "$(dirname "$dest")" && ln -sn "$src" "$dest" || die "Cannot link $dest."
}

# --- 4. Verify, and the entry point -----------------------------------------

ask() {
  local input
  echo ""
  read -rp "$1 [y/n] " input || die "" "No answer; set DOTFILES_UNATTENDED=1 to run without questions."
  [[ "$input" == "y" ]]
}

# verify <index...>: every given plan entry is linked to its source.
verify() {
  local i
  local -a wrong=()
  for i in ${@+"$@"}; do
    is_linked "${PLAN_SRC[i]}" "${PLAN_DEST[i]}" || wrong+=("  ${PLAN_DEST[i]} (should link to ${PLAN_SRC[i]})")
  done
  (( ${#wrong[@]} == 0 )) || die "Not linked to their source:" "${wrong[@]}"
}

# link_main <f|d> <this_repo_dir> [--check]
link_main() {
  local only="$1" i
  if (( $# > 3 )) || [[ "${3:---check}" != "--check" ]]; then die "Usage: $(basename "$0") [--check]"; fi
  # A session worktree is deleted after its merge, and every link into it dies.
  [[ ! -f "$2/.git" ]] || die "$2 is a git worktree; run the linker of the real clone."
  if [[ "$OS_NAME" == "windows" ]]; then check_windows_home; fi
  build_plan "$2"
  preflight
  if (( $# == 3 )); then
    verify "${!PLAN_DEST[@]}"
    echo "All ${#PLAN_DEST[@]} links are in place"
    exit 0
  fi
  if [[ "$OS_NAME" == "windows" ]]; then check_windows_symlinks; fi

  echo "The following links will be in place:"
  for ((i = 0; i < ${#PLAN_DEST[@]}; i++)); do
    if [[ "${PLAN_KIND[i]}" == "$only" ]]; then echo "  ${PLAN_DEST[i]} -> ${PLAN_SRC[i]}"; fi
  done

  # Links that are already right are never touched, whatever is chosen here.
  recreate_links="true"
  skip_existing="false"
  if [[ "${DOTFILES_UNATTENDED:-0}" == "1" ]]; then
    echo ""
    echo "Running unattended (DOTFILES_UNATTENDED=1): links that point elsewhere are"
    echo "replaced; real files and directories are backed up (.bak...), then linked."
  else
    ask "Replace existing symbolic links that point elsewhere?" || recreate_links="false"
    if ask "Skip destinations where a real file or directory exists (otherwise: back up, then link)?"; then
      skip_existing="true"
    fi
    if ! ask "Continue?"; then
      echo "Nothing happened. Exiting script"
      exit 0
    fi
  fi

  echo ""
  local -a done_idx=()
  for ((i = 0; i < ${#PLAN_DEST[@]}; i++)); do
    [[ "${PLAN_KIND[i]}" == "$only" ]] || continue
    if link_entry "${PLAN_SRC[i]}" "${PLAN_DEST[i]}"; then done_idx+=("$i"); fi
  done

  verify ${done_idx[@]+"${done_idx[@]}"}
  echo "Script finished: ${#done_idx[@]} links in place"
}
