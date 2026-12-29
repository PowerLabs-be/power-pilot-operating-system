#!/bin/bash
# The build of a board ends, hours later, with a look for the old name. Try that
# now with the name of every board. Usage: tests/test_names.sh <directory made by
# scripts/prepare-upstream.sh>
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
os="${1:?usage: $0 <prepared upstream directory>}"
check="${repo}/power-pilot/scripts/old-name.sh"
out=$(mktemp -d)
trap 'rm -rf "${out}"' EXIT
fail() { echo "not ok - $*"; exit 1; }

for id in $(jq -r '.[].id' "${repo}/boards.json"); do
    meta=$(grep -lx "BOARD_ID=${id}" "${os}"/buildroot-external/board/*/*/meta) || fail "no board ${id}"
    name=$(sed -n 's/^BOARD_NAME="\(.*\)"$/\1/p' "${meta}")
    [ -n "${name}" ] || fail "${id} has no name"
    # The two lines of upstream's post-build.sh that have it
    printf 'VERSION="19.0 (%s)"\nVARIANT="Power Pilot OS %s"\n' "${name}" "${name}" > "${out}/new"
    "${check}" "${name}" "${out}/new" || fail "${id} may be called ${name}"
    printf 'VARIANT="Home Assistant OS %s"\n' "${name}" > "${out}/old"
    ! "${check}" "${name}" "${out}/new" "${out}/old" > /dev/null || fail "${id}: the old name is not found"
    echo "ok - ${id}: ${name}"
done
