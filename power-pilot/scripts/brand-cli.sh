#!/bin/bash
# Rename the texts of the host CLI (`ha`). Runs on the unpacked source, before
# the build. Usage: brand-cli.sh <source dir of home-assistant/cli>
set -euo pipefail

src="${1:?usage: $0 <cli source dir>}"
banner="${src}/cmd/banner.go"

fail() { echo "ERROR: brand-cli.sh: $*" >&2; exit 1; }

[ "$(grep -c '^const haBanner = `$' "${banner}")" = 1 ] || fail "the banner is not where it was, check cmd/banner.go"
[ "$(grep -c '^Welcome to the Home Assistant command line interface\.$' "${banner}")" = 1 ] || fail "the welcome line changed, check cmd/banner.go"

# The banner is the Home Assistant logo in characters, so it is replaced as a whole
awk '
    /^const haBanner = `$/ {
        print
        print "  ___                       ___ _ _     _"
        print " | _ \\_____ __ _____ _ _   | _ (_) |___| |_"
        print " |  _/ _ \\ V  V / -_) \x27_|  |  _/ | / _ \\  _|"
        print " |_| \\___/\\_/\\_/\\___|_|    |_| |_|_\\___/\\__|"
        print ""
        skip = 1
        next
    }
    skip && /^Welcome to / { skip = 0 }
    !skip
' "${banner}" > "${banner}.new"
mv "${banner}.new" "${banner}"

# Import paths are written "home-assistant", so only texts match. A few help
# texts break the line between the two words.
find "${src}/cmd" -name '*.go' ! -name '*_test.go' -exec \
    perl -0pi -e 's/Home Assistant/Power Pilot/g; s/\bHome(\s+)Assistant\b/Power$1Pilot/g' {} +

if grep -rnE --include='*.go' --exclude='*_test.go' 'Home Assistant|Nabu Casa' "${src}/cmd"; then
    fail "the lines above still carry the old name"
fi
grep -q '^Welcome to the Power Pilot command line interface\.$' "${banner}" || fail "the welcome line is missing"
