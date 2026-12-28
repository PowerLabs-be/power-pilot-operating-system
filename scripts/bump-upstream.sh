#!/bin/bash
# Move to another Home Assistant OS release: check that our fixes fit on it, look
# up the commit of the tag, write both to upstream.env and the version to NOTICE.
# Usage: scripts/bump-upstream.sh <tag>
set -euo pipefail

cd "$(dirname "$0")/.."
tag="${1:?usage: $0 <tag of home-assistant/operating-system, for example 19.0>}"
# shellcheck source=../upstream.env
. ./upstream.env

# "^{}" is the commit behind an annotated tag
refs=$(git ls-remote "${UPSTREAM_URL:-https://github.com/${UPSTREAM_REPO}}" "refs/tags/${tag}" "refs/tags/${tag}^{}")
sha=$(printf '%s\n' "${refs}" | sort -k2 | tail -n1 | cut -f1)
[[ "${sha}" =~ ^[0-9a-f]{40}$ ]] || { echo "ERROR: ${UPSTREAM_REPO} has no tag ${tag}" >&2; exit 1; }

# Before the change, because moving a fix starts at the version it was made for
./fixes.sh check "${tag}" || {
    echo "Nothing is changed yet. A fix has to move when Home Assistant changed the same file. Do this, then run this again:" >&2
    echo "  ./fixes.sh update ${tag} && ./fixes.sh save" >&2
    exit 1
}

# 19.0.rc101 is newer than 19.0.rc2, so after a rebuild the next one needs it too
respin=""
if [ -n "${RESPIN}" ] && [[ "${UPSTREAM_TAG}" == *.rc* && "${tag}" == "${UPSTREAM_TAG%.rc*}".rc* ]]; then
    respin=1
fi

sed -e "s|^UPSTREAM_TAG=.*|UPSTREAM_TAG=${tag}|" \
    -e "s|^UPSTREAM_SHA=.*|UPSTREAM_SHA=${sha}|" \
    -e "s|^RESPIN=.*|RESPIN=${respin}|" upstream.env > upstream.env.new
mv upstream.env.new upstream.env
sed -e "s|^Based on Home Assistant Operating System [^ ]*|Based on Home Assistant Operating System ${tag}|" NOTICE > NOTICE.new
mv NOTICE.new NOTICE
grep '^UPSTREAM\|^RESPIN' upstream.env
