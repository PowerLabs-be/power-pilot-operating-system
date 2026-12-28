#!/usr/bin/env bash
# Our own changes to the source of Home Assistant. Each one is a patch in fixes/.
#
#   ./fixes.sh open               put the source in work/, with every fix as a commit
#   ./fixes.sh backport <commit>  add a change that Home Assistant made but did not release yet,
#                                 by the address of the merged commit on GitHub
#   ./fixes.sh save               write the commits in work/ back to fixes/
#   ./fixes.sh check [version]    do the fixes fit on the version we use, or on another one?
#   ./fixes.sh update <version>   move the fixes in work/ to another version
#
# Make a fix: open, change and commit in work/ like in any repository, save.
# This file is the same in every repository; fixes/config.sh has the differences.
set -euo pipefail

cd "$(dirname "$0")"
root="$PWD"
work="$root/work"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# UPSTREAM_URL: the source. PINNED: the version we use.
# PINNED_COMMIT: only when that version has no tag, such as a development build.
. fixes/config.sh

fail() {
  echo "fixes: $*" >&2
  exit 1
}

in_work() {
  git -C "$work" -c commit.gpgsign=false -c advice.detachedHead=false "$@"
}

fixes() {
  find "$root/fixes" -name '*.patch' | LC_ALL=C sort
}

# Get one version, without the history
fetch() { # <version>
  local ref="refs/tags/$1"
  [[ "$1" != "$PINNED" ]] || ref="${PINNED_COMMIT:-$ref}"
  if [[ ! -e "$work/.git" ]]; then
    git init --quiet "$work"
    in_work remote add origin "$UPSTREAM_URL"
  fi
  in_work rev-parse --quiet --verify "refs/tags/$1^{commit}" >/dev/null ||
    in_work fetch --quiet --depth 1 origin "$ref:refs/tags/$1" ||
    fail "Home Assistant has no version $1"
}

# The version that work/ is based on
base() {
  in_work describe --tags --abbrev=0 HEAD 2>/dev/null
}

is_open() {
  in_work rev-parse --quiet --verify refs/heads/fixes >/dev/null 2>&1
}

# Write the commits as patches. The same commits always give the same files.
export_to() { # <folder>
  mkdir -p "$1"
  in_work format-patch --quiet --zero-commit --no-numbered --no-signature \
    --no-stat --full-index --output-directory "$1" "$(base)..HEAD"
}

# One number for all the patches in a folder
fingerprint() { # <folder>
  find "$1" -name '*.patch' | LC_ALL=C sort | while IFS= read -r fix; do cat "$fix"; done |
    git hash-object --stdin
}

# Note what work/ was made from: the patches, and the version we use
remember() {
  echo "$(fingerprint "$root/fixes") $PINNED" >"$(in_work rev-parse --absolute-git-dir)/fixes-saved"
}

saved() { # <1: the patches, 2: the version>
  cut -d' ' -f"$1" "$(in_work rev-parse --absolute-git-dir)/fixes-saved" 2>/dev/null || true
}

# Did nobody change fixes/ since work/ was made?
fixes_unchanged() {
  [[ "$(fingerprint "$root/fixes")" == "$(saved 1)" ]]
}

# Stop when a commit or a rebase in work/ is not finished
finished() {
  local git_dir
  git_dir="$(in_work rev-parse --absolute-git-dir)"
  if [[ -e "$git_dir/rebase-merge" || -e "$git_dir/rebase-apply" || -e "$git_dir/CHERRY_PICK_HEAD" ]]; then
    fail "git is not finished in work/. Solve the conflict there first, 'git status' says how"
  fi
  if [[ -n "$(in_work status --porcelain)" ]]; then
    fail "work/ has changes that are not committed"
  fi
}

# Stop when work/ has something that was never saved to fixes/
nothing_unsaved() {
  is_open || return 0
  finished
  export_to "$tmp/now"
  local now
  now="$(fingerprint "$tmp/now")"
  if [[ "$now" != "$(saved 1)" && "$now" != "$(fingerprint "$root/fixes")" ]]; then
    fail "work/ has commits that are not in fixes/. To keep them: ./fixes.sh save. To drop them: delete the folder work/"
  fi
}

# Is every file that a fix changes now exactly what it was when it was saved? When
# not, git may have put it in the wrong place: it looks at a few lines around a
# change, and Home Assistant repeats a lot of code. A patch from GitHub has only the
# first part of each id. One without any id says nothing about the result.
exact() { # <fix>
  local files
  files="$(in_work ls-files --stage)"
  grep -q '^index ' "$1" || ! grep -q '^@@ ' "$1" || return 1
  sed -n 's/^index [0-9a-f]*\.\.\([0-9a-f]*\).*/\1/p' "$1" | while IFS= read -r id; do
    [[ "$id" =~ ^0+$ ]] || grep -q "^[0-7]* $id" <<<"$files" || exit 1
  done
}

open() {
  nothing_unsaved
  fetch "$PINNED"
  in_work checkout --quiet -B fixes "refs/tags/$PINNED"
  local fix
  while IFS= read -r fix; do
    if ! in_work am --quiet --keep-non-patch --3way "$fix" || ! exact "$fix"; then
      # Nothing may look open now, because save would drop the other fixes
      in_work am --abort 2>/dev/null || true
      in_work checkout --quiet --detach
      in_work branch --quiet -D fixes
      fail "${fix##*/} was not made for $PINNED. Start with the version it was made for: PINNED=<that version> ./fixes.sh open, then ./fixes.sh update $PINNED"
    fi
  done < <(fixes)
  remember
  echo "work/ has $PINNED with $(fixes | wc -l | tr -d ' ') fixes. Commit there, then: ./fixes.sh save"
}

backport() { # <commit, or its address on GitHub>
  local id="${1%%[?#]*}"
  id="${id##*/}"
  local where="On the page of the pull request, click the id after 'merged commit' and copy the address"
  [[ "$id" =~ ^[0-9a-f]{40}$ ]] || fail "this is not the address or the full id (40 characters) of a commit. $where"
  # Somebody can have removed a fix, or raised the version, since work/ was made
  if is_open && fixes_unchanged && [[ "$(base)" == "$PINNED" || "$(saved 2)" == "$PINNED" ]]; then
    finished
  else
    open
  fi
  # Two deep: a change is the difference with the commit before it
  in_work fetch --quiet --depth 2 origin "$id" || fail "there is no commit $id in $UPSTREAM_URL"
  if in_work rev-parse --quiet --verify FETCH_HEAD^2 >/dev/null; then
    fail "this commit only joins two branches, it is not a fix. $where"
  fi
  if [[ ! "$(in_work show --no-patch --format=%s FETCH_HEAD)" =~ \(#[0-9]+\)$ ]]; then
    fail "this can be one part of a fix: the title has no number of a pull request. $where. Sure that you want only this? git -C work cherry-pick -x $id"
  fi
  in_work cherry-pick -x FETCH_HEAD ||
    fail "this does not fit on $(base). Solve it in work/, 'git status' says how. Then: ./fixes.sh save"
  echo "Added. Now: ./fixes.sh save"
}

save() {
  is_open || fail "nothing to save, start with ./fixes.sh open"
  finished
  fixes_unchanged ||
    fail "fixes/ changed since work/ was made, and saving would undo that. Put fixes/ back with git, save, and make that change again. Nothing to keep in work/? Then delete that folder"
  export_to "$tmp/new"
  fixes | while IFS= read -r fix; do rm "$fix"; done
  find "$tmp/new" -name '*.patch' -exec mv {} "$root/fixes/" \;
  remember
  echo "fixes/ has $(fixes | wc -l | tr -d ' ') fixes, made for $(base)"
  if [[ "$(base)" != "$PINNED" ]]; then
    echo "The version we use is still $PINNED, change that too"
  fi
}

# Uses only the index, so it needs no name for git and leaves work/ alone
try_on() { # <version>
  local fix tree bad=0
  in_work read-tree "refs/tags/$1"
  while IFS= read -r fix; do
    tree="$(in_work write-tree)"
    if in_work apply --cached "$fix" 2>/dev/null && exact "$fix"; then
      echo "fits:        ${fix##*/}"
      continue
    fi
    bad=1
    in_work read-tree --reset "$tree"
    if ! in_work apply --cached --3way "$fix" >/dev/null 2>&1; then
      echo "conflict:    ${fix##*/} needs work on $1"
      # Leave this one out and go on with the others
      in_work read-tree --reset "$tree"
    elif [[ "$(in_work write-tree)" == "$tree" ]]; then
      echo "in upstream: ${fix##*/} is part of $1, it can go"
    else
      echo "moved:       ${fix##*/} fits after ./fixes.sh update $1"
    fi
  done < <(fixes)
  return "$bad"
}

check() { # [version]
  local version="${1:-$PINNED}"
  nothing_unsaved
  fetch "$PINNED"
  fetch "$version"
  export GIT_INDEX_FILE="$tmp/index"
  # A fix on top of another one can only be compared when git knows the first
  [[ "$version" == "$PINNED" ]] || try_on "$PINNED" >/dev/null || true
  try_on "$version"
}

update() { # <version>
  # The version we use may be changed already: work/ still has the old one
  if is_open && fixes_unchanged; then
    finished
  else
    open
  fi
  local old
  old="$(base)"
  fetch "$1"
  in_work rebase --quiet --onto "refs/tags/$1" "refs/tags/$old" fixes ||
    fail "a fix does not fit on $1. Solve it in work/, 'git status' says how. Then: ./fixes.sh save"
  echo "work/ is now $1. Next: ./fixes.sh save, and change the version we use"
}

case "${1:-}" in
  open | save) "$1" ;;
  check) check "${2:-}" ;;
  backport | update) "$1" "${2:?usage: ./fixes.sh $1 <$([[ $1 == update ]] && echo version || echo commit)>}" ;;
  *)
    sed -n '2,12s/^# \{0,1\}//p' "$0"
    exit 1
    ;;
esac
