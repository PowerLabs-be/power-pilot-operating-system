#!/bin/bash
# All quick tests, needs Docker. The scripts for the device run in Alpine,
# which has the same shell and small tools (busybox) as Home Assistant OS.
set -euo pipefail

cd "$(dirname "$0")/.."
scripts=$(git ls-files -co --exclude-standard | grep -E '\.sh$|power-pilot-adopt$|^tests/stubs/')
if command -v shellcheck > /dev/null; then
    xargs shellcheck <<< "${scripts}"
else
    xargs docker run --rm -v "${PWD}:/mnt:ro" koalaman/shellcheck:stable <<< "${scripts}"
fi
echo "ok - shellcheck"
docker run --rm -v "${PWD}:/repo:ro" -e TEST_SH=/bin/ash alpine:3.23 \
    sh -euc 'apk add --quiet --no-cache bash jq python3 > /dev/null; for t in adopt migrate version_file; do sh /repo/tests/test_$t.sh; done; python3 -B /repo/tests/test_lan_filter.py'
tests/test_pki.sh
docker run --rm -v "${PWD}:/repo:ro" debian:trixie bash -euc 'export DEBIAN_FRONTEND=noninteractive
    { apt-get update && apt-get install -y --no-install-recommends rauc erofs-utils squashfs-tools openssl git; } > /tmp/log 2>&1 || { cat /tmp/log; exit 1; }
    /repo/tests/test_signing.sh'
