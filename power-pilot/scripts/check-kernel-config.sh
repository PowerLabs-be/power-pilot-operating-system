#!/bin/bash
# The kernel drops an option without a word when its name is wrong, when it needs
# another option, or when the kernel of this board does not have it. Stop then.
# Usage: check-kernel-config.sh <.config of the kernel> <our files with options...>
set -euo pipefail

config="${1:?usage: $0 <.config> <file...>}"
shift

lost=0
while IFS= read -r line || [ -n "${line}" ]; do
    name="${line#\# }"
    name="${name%%[= ]*}"
    case "${line}" in
        "# CONFIG_"*" is not set") grep -q "^${name}=" "${config}" || continue ;;
        "" | "#"*) continue ;;
        *) ! grep -qxF -- "${line}" "${config}" || continue ;;
    esac
    echo "ERROR: kernel option '${line}' did not arrive, this kernel has: $(grep -E "^(# )?${name}[= ]" "${config}" || echo "no ${name}")" >&2
    lost=1
done < <(cat "$@")
[ "${lost}" = 0 ] || exit 1
echo "All our kernel options arrived"
