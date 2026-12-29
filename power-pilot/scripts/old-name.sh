#!/bin/bash
# Look for the old name in files that people see, and fail when it is there.
# Usage: old-name.sh <name of the board> <file>...
# The name of the board is the name of the hardware. "Home Assistant Green" is what
# the device is called, so that one stays.
set -euo pipefail

board="${1:?usage: $0 <name of the board> <file>...}"
shift
found=0
for file in "$@"; do
    if BOARD="${board}" perl -pe 's/\Q$ENV{BOARD}\E//g' "${file}" | grep -nE 'Home Assistant|home-assistant\.io'; then
        echo "in ${file}"
        found=1
    fi
done
exit "${found}"
