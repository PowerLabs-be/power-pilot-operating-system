#!/usr/bin/env bash
# Our own changes to the source of Home Assistant. Each one is a patch in fixes/.
#
#   ./fixes.sh open               put the source in work/, with every fix as a commit
#   ./fixes.sh backport <commit>  add a change that Home Assistant made but did not release yet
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
  in_work format-patch --quiet --zero-commit --no-numbered --no-signature \
    --no-stat --full-index --output-directory "$1" "$(base)..HEAD"
}

# Stop when work/ has something that is not in fixes/ yet
nothing_unsaved() {
  is_open || return 0
  finished
  local now
  now="$(mktemp -d)"
  export_to "$now"
  if ! diff -r --exclude=config.sh --exclude=README.md "$now" "$root/fixes" >/dev/null; then
    fail "work/ and fixes/ are different. To keep what is in work/: ./fixes.sh save. To drop it: delete the folder work/"
  fi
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

open() {
  nothing_unsaved
  fetch "$PINNED"
  in_work checkout --quiet -B fixes "refs/tags/$PINNED"
  local fix
  while IFS= read -r fix; do
    if ! in_work am --quiet --keep-non-patch --3way "$fix"; then
      # Nothing may look open now, because save would drop the other fixes
      in_work am --abort
      in_work checkout --quiet --detach
      in_work branch --quiet -D fixes
      fail "${fix##*/} does not fit on $PINNED. When it was made for an older version: PINNED=<that version> ./fixes.sh open, then ./fixes.sh update $PINNED"
    fi
  done < <(fixes)
  echo "work/ has $PINNED with $(fixes | wc -l | tr -d ' ') fixes. Commit there, then: ./fixes.sh save"
}

backport() { # <commit>
  [[ "$1" =~ ^[0-9a-f]{40}$ ]] || fail "give the full id of the commit, 40 characters"
  is_open || open
  finished
  # Two deep: a change is the difference with the commit before it
  in_work fetch --quiet --depth 2 origin "$1"
  in_work cherry-pick -x FETCH_HEAD ||
    fail "this does not fit on $(base). Solve it in work/, 'git status' says how. Then: ./fixes.sh save"
  echo "Added. Now: ./fixes.sh save"
}

save() {
  is_open || fail "nothing to save, start with ./fixes.sh open"
  finished
  local new
  new="$(mktemp -d)"
  export_to "$new"
  fixes | while IFS= read -r fix; do rm "$fix"; done
  find "$new" -name '*.patch' -exec mv {} "$root/fixes/" \;
  echo "fixes/ has $(fixes | wc -l | tr -d ' ') fixes, made for $(base)"
  if [[ "$(base)" != "$PINNED" ]]; then
    echo "The version we use is still $PINNED, change that too"
  fi
}

# Uses only the index, so it needs no name for git and leaves work/ alone
check() { # [version]
  local version="${1:-$PINNED}" fix tree bad=0
  fetch "$PINNED"
  fetch "$version"
  GIT_INDEX_FILE="$(mktemp -d)/index"
  export GIT_INDEX_FILE
  in_work read-tree "refs/tags/$version"
  while IFS= read -r fix; do
    tree="$(in_work write-tree)"
    if in_work apply --cached --check --reverse "$fix" 2>/dev/null; then
      echo "in upstream: ${fix##*/} is part of $version, it can go"
      bad=1
    elif in_work apply --cached "$fix" 2>/dev/null; then
      echo "fits:        ${fix##*/}"
    elif in_work apply --cached --3way "$fix" >/dev/null 2>&1; then
      echo "moved:       ${fix##*/} fits after ./fixes.sh update $version"
      bad=1
    else
      echo "conflict:    ${fix##*/} needs work on $version"
      bad=1
      # Leave this one out and go on with the others
      in_work read-tree --reset "$tree"
    fi
  done < <(fixes)
  unset GIT_INDEX_FILE
  return "$bad"
}

update() { # <version>
  is_open || open
  finished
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
    sed -n '2,11s/^# \{0,1\}//p' "$0"
    exit 1
    ;;
esac
