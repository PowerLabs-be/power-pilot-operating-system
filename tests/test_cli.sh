#!/bin/bash
# Rename the texts of the CLI version that upstream uses, and build it if there is
# a Go compiler. Usage: tests/test_cli.sh <directory made by scripts/prepare-upstream.sh>
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
out=$(mktemp -d)
trap 'rm -rf "${out}"' EXIT

version=$(sed -n 's/^HA_CLI_VERSION = //p' "${1:?usage: $0 <prepared upstream directory>}/buildroot-external/package/ha-cli/ha-cli.mk")
mkdir "${out}/cli"
curl -fsSL --retry 3 "https://codeload.github.com/home-assistant/cli/tar.gz/refs/tags/${version}" | tar -xz --strip-components 1 -C "${out}/cli"
"${repo}/power-pilot/scripts/brand-cli.sh" "${out}/cli"
if command -v go > /dev/null; then
    (cd "${out}/cli" && GOFLAGS=-buildvcs=false go build -o "${out}/ha" .)
    grep -q "The Power Pilot CLI" <("${out}/ha" --help)
fi
echo "ok - CLI ${version}"
