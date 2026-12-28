#!/bin/bash
# Add power-pilot/power-pilot.config to the .config of a board and check that
# every setting survived. Runs in the build container, in the directory of the
# prepared upstream source, after "make <board>_defconfig".
# Usage: scripts/configure.sh [.config]
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
config="${1:-output/.config}"

fail() { echo "ERROR: configure.sh: $*" >&2; exit 1; }
known() { jq -e --arg id "$1" 'any(.[]; .id == $id)' "${repo}/boards.json" > /dev/null; }
ours() { [[ " ${boards} " == *" ${board} "* ]]; }

defconfig=$(sed -n 's|^BR2_DEFCONFIG=".*/\(.*\)_defconfig"$|\1|p' "${config}")
board=$(jq -er --arg d "${defconfig}" '.[] | select(.defconfig == $d) | .id' "${repo}/boards.json") \
    || fail "boards.json has no board with defconfig '${defconfig}'"

names=()
while IFS= read -r line || [ -n "${line}" ]; do
    # [rpi4-64 yellow] NAME=...: only for these boards
    boards="${board}"
    if [[ "${line}" =~ ^\[(.*)\]\ (.*)$ ]]; then
        boards="${BASH_REMATCH[1]}" line="${BASH_REMATCH[2]}"
        for name in ${boards}; do
            known "${name}" || fail "boards.json has no board '${name}'"
        done
    fi

    if [[ "${line}" =~ ^(BR2_[A-Za-z0-9_]+)=([yn]|[0-9]+)$ ]]; then
        name="${BASH_REMATCH[1]}" value="${BASH_REMATCH[2]}"
        ours || continue
        new="${name}=${value}"
        [ "${value}" != n ] || new="# ${name} is not set"
    elif [[ "${line}" =~ ^(BR2_[A-Za-z0-9_]+)(\+|\^)?=\"(.*)\"$ ]]; then
        name="${BASH_REMATCH[1]}" how="${BASH_REMATCH[2]}" value="${BASH_REMATCH[3]}"
        for file in ${value//'$(BR2_EXTERNAL_POWERPILOT_PATH)'/${repo}/power-pilot}; do
            [[ "${file}" != "${repo}"/* ]] || [ -e "${file}" ] || fail "${name}: there is no ${file#"${repo}/"}"
        done
        ours || continue
        old=$(grep "^${name}=\"" "${config}") || fail "${name} is not set for ${board}, upstream changed it"
        old="${old#*=\"}"
        old="${old%\"}"
        if [ -n "${how}" ] && [[ " ${old} " == *" ${value} "* ]]; then
            value="${old}" # done before
        elif [ "${how}" = "+" ]; then
            value="${old} ${value}"
        elif [ "${how}" = "^" ]; then
            value="${value} ${old}"
        fi
        new="${name}=\"${value}\""
    else
        fail "can't read '${line}'"
    fi
    grep -v -e "^${name}=" -e "^# ${name} is not set\$" "${config}" > "${config}.new"
    echo "${new}" >> "${config}.new"
    mv "${config}.new" "${config}"
    names+=("${name}")
done < <(grep -v '^#\|^$' "${repo}/power-pilot/power-pilot.config")

setting() { grep -e "^$1=" -e "^# $1 is not set\$" "${config}" || echo "# $1 is not set"; }
expected=$(for name in "${names[@]}"; do setting "${name}"; done | sort -u)

make O="$(cd "$(dirname "${config}")" && pwd)" olddefconfig

# Buildroot drops a name it does not know, or that needs something else, without a word
while IFS= read -r line; do
    name="${line#\# }"
    name="${name%%[= ]*}"
    actual=$(setting "${name}")
    [ "${actual}" = "${line}" ] || fail "lost by olddefconfig on ${board}: ${line}"
    echo "ok ${line}"
done <<< "${expected}"
