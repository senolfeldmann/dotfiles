#!/usr/bin/env bash
# Tests for link-dirs.sh and link-files.sh. Works on throwaway homes in the
# temp directory and never touches the real one. Runs on every supported OS;
# on macOS start it with the system bash to cover 3.2:
#   /bin/bash scripts/link/test-linkers.sh
set -uo pipefail

LINK_DIR="$(cd "$(dirname "$0")" && pwd -P)"
# Every path below hangs on ROOT, and it is deleted at the end. Without a temp
# directory it must not become anything else: `cd ""` succeeds and stays where
# it is, so a failed mktemp inside `cd "$(...)"` would delete the caller's folder.
no_temp() { echo "Cannot create a temporary directory; no test was run." >&2; exit 1; }
ROOT="$(mktemp -d)" && [[ -n "$ROOT" && -d "$ROOT" ]] || no_temp
# Resolved: below a symlink (macOS: /var) the linker would name the same paths differently.
ROOT="$(cd "$ROOT" && pwd -P)" && [[ "$ROOT" == /?* ]] || no_temp
trap 'chmod -R u+rwX "$ROOT" 2>/dev/null; rm -rf "$ROOT"' EXIT
case "$(uname -s)" in
  Linux) OS=linux ;; Darwin) OS=darwin ;; *_NT-*) OS=windows; export MSYS=winsymlinks:nativestrict ;;
esac
FAILED=0
COUNT=0
H="" P="" OUT="" RC=0
ANSWERS=""  # what run types in, for the interactive cases

ok() { # ok <what> <command...>
  local what="$1"; shift
  COUNT=$((COUNT + 1))
  if ! "$@"; then
    FAILED=$((FAILED + 1))
    echo "FAIL [$CASE] $what"
    printf '%s\n' "$OUT" | sed 's/^/    | /'
  fi
}
not() { ! "$@"; }
says() { [[ "$OUT" == *"$1"* ]]; }
rc_is() { [[ "$RC" == "$1" ]]; }
failed() { [[ "$RC" != 0 ]]; }
content() { [[ "$(cat "$1" 2>/dev/null)" == "$2" ]]; }
# What a program outside of Git Bash sees: the names in a directory.
native_ls() {
  if [[ "$OS" == "windows" ]]; then
    P="$(cygpath -m "$(dirname "$1")")/$(basename "$1")" "$(cygpath -S)/WindowsPowerShell/v1.0/powershell.exe" \
      -NoProfile -Command '[IO.Directory]::GetFileSystemEntries($env:P) | ForEach-Object { [IO.Path]::GetFileName($_) }' 2>&1 | tr -d '\r'
  else
    ls "$1"
  fi
}
lists() { [[ "$(native_ls "$1")" == "$2" ]]; }
links_to() { [[ -h "$1" && "$(readlink "$1")" == "$2" && "$1" -ef "$2" ]]; }

# A home with this repo and a private one, both small.
new_home() {
  CASE="$1"
  H="$(mktemp -d "$ROOT/home.XXXXXX")" && [[ -n "$H" ]] || no_temp
  P="$H/dotfiles-private"
  mkdir -p "$H/dotfiles/scripts/link" "$H/dotfiles/file-links/home" \
           "$P/file-links/claude" "$P/file-links/codex" "$P/dir-links/claude/hooks" "$P/dir-links/agents/skills/one"
  cp "$LINK_DIR"/*.sh "$H/dotfiles/scripts/link/"
  echo pub > "$H/dotfiles/file-links/home/.pubrc"
  echo set > "$P/file-links/claude/settings.json"
  echo cdx > "$P/file-links/codex/hooks.json"
  echo hook > "$P/dir-links/claude/hooks/h.py"
  echo skill > "$P/dir-links/agents/skills/one/SKILL.md"
  ln -s ../agents/skills "$P/dir-links/claude/skills"
  # On Windows the link goes to what the repo's symlink points to (see plan_tree).
  SKILLS="$P/dir-links/claude/skills"
  if [[ "$OS" == "windows" ]]; then SKILLS="$P/dir-links/agents/skills"; fi
  local os
  for os in linux darwin windows; do
    mkdir -p "$P/file-links.$os/config"
    echo "$os" > "$P/file-links.$os/config/os-$os"
  done
}
run() { # run <script[ --check]> [VAR=value...]
  local script="${1%% *}" up="$H" check=""; [[ "$1" == *" "* ]] && check="${1#* }"; shift
  if [[ "$OS" == "windows" ]]; then up="$(cygpath -w "$H")"; fi
  # MSYS= : the linker has to ask for native symlinks itself.
  OUT="$(printf '%b' "$ANSWERS" | env MSYS= HOME="$H" USERPROFILE="$up" DOTFILES_UNATTENDED=1 ${@+"$@"} \
         "$BASH" "$H/dotfiles/scripts/link/$script" ${check:+"$check"} 2>&1)"
  RC=$?
}
both() { run link-dirs.sh; [[ "$RC" == 0 ]] && run link-files.sh; }
# Everything in the home and the repos with type and link text, to prove "unchanged".
snap() { (cd "$H" && find . | LC_ALL=C sort | while IFS= read -r p; do
  if [[ -h "$p" ]]; then echo "$p -> $(readlink "$p")"; elif [[ -f "$p" ]]; then echo "$p $(cksum < "$p")"; else echo "$p/"; fi; done); }
unchanged() { [[ "$(snap)" == "$BEFORE" ]]; }
all_linked() {
  links_to "$H/.claude/hooks" "$P/dir-links/claude/hooks" &&
  links_to "$H/.claude/skills" "$SKILLS" &&
  links_to "$H/.agents/skills" "$P/dir-links/agents/skills" &&
  links_to "$H/.claude/settings.json" "$P/file-links/claude/settings.json" &&
  links_to "$H/.codex/hooks.json" "$P/file-links/codex/hooks.json" &&
  links_to "$H/.config/os-$OS" "$P/file-links.$OS/config/os-$OS"
}

new_home "fresh home"
BEFORE="$(snap)"
run "link-files.sh --check"
ok "--check: red while nothing is linked" failed
ok "--check: names a missing link" says "$H/.claude/skills"
ok "--check: changes nothing" unchanged
both
ok "exit 0" rc_is 0
ok "every entry linked, also the one that is a symlink in the repo" all_linked
ok "skills readable through the link" content "$H/.claude/skills/one/SKILL.md" skill
ok "other programs can list the skills" lists "$H/.claude/skills" one
ok "other programs can list the hooks" lists "$H/.claude/hooks" h.py
ok "only this OS's tree" [ "$(ls "$H/.config")" = "os-$OS" ]
if [[ "$OS" == "windows" ]]; then
  ok "public repo not linked on Windows" not test -e "$H/.pubrc"
else
  ok "public repo linked" links_to "$H/.pubrc" "$H/dotfiles/file-links/home/.pubrc"
fi
BEFORE="$(snap)"
both
ok "re-run: exit 0" rc_is 0
ok "re-run: nothing changed" unchanged
ok "re-run: no link touched" not says "Linking:"
run "link-files.sh --check"
ok "--check: green" rc_is 0
ok "--check: changes nothing when green" unchanged
rm "$H/.claude/hooks"; ln -s "$P/dir-links/agents/skills" "$H/.claude/hooks"
run "link-files.sh --check"
ok "--check of either linker sees a wrong link of the other kind" failed
BEFORE="$(snap)"
run "link-files.sh --chekc"
ok "unknown argument refused" says "Usage"
ok "unknown argument: nothing changed" unchanged

new_home "each linker links only its own kind"
run link-files.sh
ok "link-files.sh: no directory" [ ! -e "$H/.claude/hooks" ]
ok "link-files.sh: its files" links_to "$H/.claude/settings.json" "$P/file-links/claude/settings.json"
new_home "each linker links only its own kind"
run link-dirs.sh
ok "link-dirs.sh: no file" [ ! -e "$H/.claude/settings.json" ]
ok "link-dirs.sh: its directories" links_to "$H/.claude/hooks" "$P/dir-links/claude/hooks"

new_home "real files and wrong links are replaced, real content kept"
mkdir -p "$H/.claude/hooks" "$H/.codex" "$H/elsewhere"
echo mine > "$H/.claude/hooks/mine"; echo local > "$H/.claude/settings.json"; echo older > "$H/.claude/settings.json.bak"; echo old > "$H/.claude/settings.json.bak.1"
ln -s "$H/elsewhere" "$H/.claude/skills"; echo e > "$H/elsewhere/e"; ln -s "$H/nowhere" "$H/.codex/hooks.json"
both
ok "exit 0" rc_is 0
ok "all linked" all_linked
ok "directory backed up" content "$H/.claude/hooks.bak/mine" mine
ok "older backup kept" content "$H/.claude/settings.json.bak" older
ok "second one too" content "$H/.claude/settings.json.bak.1" old
ok "file backed up under a free name" content "$H/.claude/settings.json.bak.2" local
ok "target of the wrong link untouched" content "$H/elsewhere/e" e

new_home "junk files in the trees are ignored"
touch "$P/dir-links/.DS_Store" "$P/dir-links/claude/.DS_Store" "$P/dir-links/claude/.gitkeep" \
      "$P/file-links/.gitkeep" "$P/file-links/claude/.DS_Store" "$P/file-links/claude/.gitkeep"
both
ok "exit 0" rc_is 0
ok "all linked" all_linked
ok "no link to junk" [ -z "$(find "$H/.claude" -maxdepth 1 \( -name .DS_Store -o -name .gitkeep \))" ]

new_home "a right link by another route is re-made"
mkdir -p "$H/.claude"; ln -s "$P/dir-links/agents/skills" "$H/.claude/skills"
both
ok "all linked" all_linked

# --- Aborts: exit non-zero, nothing changed -----------------------------------

# aborts <message part> [VAR=value...]: both linkers refuse and change nothing.
aborts() {
  local msg="$1" s; shift
  BEFORE="$(snap)"
  for s in link-dirs.sh link-files.sh "link-files.sh --check"; do
    # --check does not need the right to create links
    if [[ "$msg" == "Developer Mode" && "$s" == *--check ]]; then continue; fi
    run "$s" ${@+"$@"}
    ok "$s: exit non-zero" failed
    ok "$s: says why" says "$msg"
    ok "$s: nothing changed" unchanged
  done
}

new_home "dir entry that is no directory (symlink checked out as text)"
rm "$P/dir-links/claude/skills"; printf ../agents/skills > "$P/dir-links/claude/skills"
aborts "core.symlinks"

new_home "a folder that is no target"
mkdir -p "$P/file-links/cursor"; echo x > "$P/file-links/cursor/x"
aborts "'cursor' is no link target"

new_home "a loose file in a tree"
echo x > "$P/dir-links/x"
aborts "'x' is no link target"

new_home "a target folder that is a symlink"
ln -s claude "$P/dir-links/codex"
aborts "not a real directory"

new_home "a target folder that is a file"
echo claude > "$P/dir-links/codex"
aborts "not a real directory"

new_home "a target that is no absolute path"
echo 'target_dir() { echo "relative/$1"; }' >> "$H/dotfiles/scripts/link/_targets.sh"
aborts "must be an absolute path"

for tool in find sort; do
  new_home "$tool fails"
  mkdir "$H/shim"; printf '#!/bin/sh\necho no >&2\nexit 1\n' > "$H/shim/$tool"; chmod +x "$H/shim/$tool"
  aborts "Cannot read all of" "PATH=$H/shim:$PATH"
done

new_home "a file and a file below it"
mkdir -p "$P/file-links/claude/x" "$P/file-links.$OS/claude"; echo y > "$P/file-links/claude/x/y"; echo x > "$P/file-links.$OS/claude/x"
aborts "conflict"

new_home "broken symlink in a file tree"
ln -s nowhere "$P/file-links/claude/broken"
aborts "broken link"

new_home "nothing to link"
mv "$P" "$H/parked"; mv "$H/dotfiles/file-links" "$H/parked-public"
aborts "Nothing to link"

new_home "started from a git worktree"
echo "gitdir: elsewhere" > "$H/dotfiles/.git"
aborts "is a git worktree"

new_home "parent is a file"
echo x > "$H/.codex"
aborts "$H/.codex is a file"

new_home "parent is a broken link"
ln -s "$H/nowhere" "$H/.codex"
aborts "$H/.codex is a file or a broken link"

new_home "parent leads into the repo"
ln -s "$P/dir-links/agents" "$H/.agents"
aborts "leads into a source repo"

new_home "two sources for one destination"
mkdir -p "$P/file-links.$OS/claude"; echo y > "$P/file-links.$OS/claude/settings.json"
aborts "conflict"

new_home "file below a linked directory"
mkdir -p "$P/file-links/claude/hooks"; echo y > "$P/file-links/claude/hooks/x"
aborts "conflict"

if [[ "$OS" != "windows" && "$(id -u)" != 0 ]]; then
  new_home "unreadable sources"
  mkdir "$P/file-links/codex/locked"; chmod 000 "$P/file-links/codex/locked"
  run link-files.sh
  ok "folder: exit non-zero" failed
  ok "folder: says why" says "Cannot read all of"
  ok "folder: nothing linked" not test -e "$H/.claude/settings.json"

  new_home "source repo cannot be entered"
  chmod 000 "$P"
  run link-files.sh
  ok "exit non-zero" failed
  ok "nothing linked" [ ! -e "$H/.config" ]
  chmod 755 "$P"
fi

if [[ "$OS" == "windows" ]]; then
  new_home "HOME is not the Windows profile"
  mkdir "$H/other"
  aborts "Windows profile" "USERPROFILE=$(cygpath -w "$H/other")"
  new_home "no right to create symlinks"
  mkdir "$H/shim"; printf '#!/bin/sh\nexit 1\n' > "$H/shim/ln"; chmod +x "$H/shim/ln"
  aborts "Developer Mode" "PATH=$H/shim:$PATH"
  new_home "ln copies instead of linking"
  mkdir "$H/shim"; printf '#!/bin/sh\ncp "$2" "$3"\n' > "$H/shim/ln"; chmod +x "$H/shim/ln"
  aborts "Developer Mode" "PATH=$H/shim:$PATH"
fi

# --- Failures in the middle ---------------------------------------------------

REAL_LN="$(command -v ln)"
new_home "ln fails after the backup"
mkdir -p "$H/.claude" "$H/shim"; echo local > "$H/.claude/settings.json"
printf '#!/bin/sh\ncase "$*" in *settings.json*) exit 1 ;; esac\nexec "%s" "$@"\n' "$REAL_LN" > "$H/shim/ln"; chmod +x "$H/shim/ln"
run link-files.sh "PATH=$H/shim:$PATH"
ok "exit non-zero" failed
ok "the real file is kept" content "$H/.claude/settings.json.bak" local
run link-files.sh
ok "the next run repairs it" links_to "$H/.claude/settings.json" "$P/file-links/claude/settings.json"

new_home "ln claims success without linking"
mkdir "$H/shim"
printf '#!/bin/sh\ncase "$*" in *settings.json*) exit 0 ;; esac\nexec "%s" "$@"\n' "$REAL_LN" > "$H/shim/ln"; chmod +x "$H/shim/ln"
run link-files.sh "PATH=$H/shim:$PATH"
ok "exit non-zero" failed
ok "names the link" says "$H/.claude/settings.json (should link"

for tool in rm mv; do
  new_home "$tool fails on a destination"
  mkdir -p "$H/.claude" "$H/shim"; ln -s "$H/nowhere" "$H/.claude/settings.json"
  if [[ "$tool" == mv ]]; then rm "$H/.claude/settings.json"; echo local > "$H/.claude/settings.json"; fi
  printf '#!/bin/sh\ncase "$*" in *settings.json*) exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v "$tool")" > "$H/shim/$tool"; chmod +x "$H/shim/$tool"
  BEFORE="$(snap | grep settings.json)"
  run link-files.sh "PATH=$H/shim:$PATH"
  ok "exit non-zero" failed
  ok "says why" says "Cannot"
  ok "destination as it was" [ "$(snap | grep settings.json)" = "$BEFORE" ]
done

# --- Questions ----------------------------------------------------------------

# The three questions: replace other links? skip real files? continue?
interactive() {
  new_home "$1"
  mkdir -p "$H/.claude" "$H/.codex"
  echo local > "$H/.claude/settings.json"; ln -s "$H/elsewhere" "$H/.codex/hooks.json"
  BEFORE="$(snap)"; ANSWERS="$2"
  run link-files.sh DOTFILES_UNATTENDED=0
  ANSWERS=""
}
interactive "no answer" ""
ok "exit non-zero" failed
ok "says what to do" says "DOTFILES_UNATTENDED=1"
ok "nothing changed" unchanged
interactive "declined" "y\nn\nn\n"
ok "exit 0" rc_is 0
ok "nothing changed" unchanged
interactive "replace and back up" "y\nn\ny\n"
ok "exit 0" rc_is 0
ok "file linked" links_to "$H/.claude/settings.json" "$P/file-links/claude/settings.json"
ok "file backed up" content "$H/.claude/settings.json.bak" local
ok "link replaced" links_to "$H/.codex/hooks.json" "$P/file-links/codex/hooks.json"
interactive "keep both" "n\ny\ny\n"
ok "exit 0" rc_is 0
ok "file kept" content "$H/.claude/settings.json" local
ok "link kept" [ "$(readlink "$H/.codex/hooks.json")" = "$H/elsewhere" ]
ok "the rest linked" links_to "$H/.config/os-$OS" "$P/file-links.$OS/config/os-$OS"
# Elsewhere than on Windows the public repo's file is linked as well.
if [[ "$OS" == "windows" ]]; then left=1; else left=2; fi
ok "skipped ones are not counted" says "Script finished: $left links in place"

echo "bash $BASH_VERSION on $OS: $COUNT checks, $FAILED failed"
[[ "$FAILED" == 0 ]]
