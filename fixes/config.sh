# shellcheck shell=bash disable=SC2034
# For ../fixes.sh. The version is in upstream.env.
. ./upstream.env
UPSTREAM_URL="${UPSTREAM_URL:-https://github.com/${UPSTREAM_REPO}}"
PINNED="${PINNED:-${UPSTREAM_TAG}}"
