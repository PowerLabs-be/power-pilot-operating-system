#!/bin/bash
# Move to another Home Assistant OS release: look up the commit of the tag and
# write both to upstream.env, and the version to NOTICE. Usage: scripts/bump-upstream.sh <tag>
set -euo pipefail

cd "$(dirname "$0")/.."
tag="${1:?usage: $0 <tag of home-assistant/operating-system, for example 19.0>}"
# shellcheck source=../upstream.env
. ./upstream.env

# "^{}" is the commit behind an annotated tag
refs=$(git ls-remote "https://github.com/${UPSTREAM_REPO}" "refs/tags/${tag}" "refs/tags/${tag}^{}")
sha=$(printf '%s\n' "${refs}" | sort -k2 | tail -n1 | cut -f1)
[[ "${sha}" =~ ^[0-9a-f]{40}$ ]] || { echo "ERROR: ${UPSTREAM_REPO} has no tag ${tag}" >&2; exit 1; }

sed -e "s|^UPSTREAM_TAG=.*|UPSTREAM_TAG=${tag}|" \
    -e "s|^UPSTREAM_SHA=.*|UPSTREAM_SHA=${sha}|" \
    -e "s|^RESPIN=.*|RESPIN=|" upstream.env > upstream.env.new
mv upstream.env.new upstream.env
sed -e "s|^Based on Home Assistant Operating System [^ ]*|Based on Home Assistant Operating System ${tag}|" NOTICE > NOTICE.new
mv NOTICE.new NOTICE
grep '^UPSTREAM\|^RESPIN' upstream.env
