#!/bin/bash
# Add power-pilot/power-pilot.config to the .config of a board and check that
# every setting survived. Runs in the build container, in the directory of the
# prepared upstream source, after "make <board>_defconfig".
# Usage: scripts/configure.sh [.config]
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
config="${1:-output/.config}"
expected=()

fail() { echo "ERROR: configure.sh: $*" >&2; exit 1; }

while IFS= read -r line; do
    [[ "${line}" =~ ^(BR2_[A-Z0-9_]+)(\+|\^)?=\"(.*)\"$ ]] || fail "can't read '${line}'"
    name="${BASH_REMATCH[1]}" how="${BASH_REMATCH[2]}" value="${BASH_REMATCH[3]}"

    old=$(grep "^${name}=\"" "${config}") || fail "${name} is not set by the board, upstream changed it"
    [ "$(wc -l <<< "${old}")" = 1 ] || fail "${name} is set more than once"
    old="${old#*=\"}"
    old="${old%\"}"
    case " ${old} " in
        *" ${value} "*) echo "${name} is already set" ; continue ;;
    esac
    case "${how}" in
        "+") value="${old} ${value}" ;;
        "^") value="${value} ${old}" ;;
    esac
    # The last assignment wins
    echo "${name}=\"${value}\"" >> "${config}"
    expected+=("${name}=\"${value}\"")
done < <(grep -v '^#\|^$' "${repo}/power-pilot/power-pilot.config")

make O="$(cd "$(dirname "${config}")" && pwd)" olddefconfig

for line in "${expected[@]}"; do
    grep -qxF -- "${line}" "${config}" || fail "lost by olddefconfig: ${line}"
    echo "ok ${line}"
done
