#!/bin/bash
# Do our settings still fit the pinned upstream? Resolves the configuration of
# every board and renames the texts of the CLI version that upstream uses.
# Usage: tests/test_config.sh <directory made by scripts/prepare-upstream.sh>
# Needs make, gcc and the ncurses headers, as every Buildroot. No build.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
dir=$(cd "${1:?usage: $0 <prepared upstream directory>}" && pwd)
out=$(mktemp -d)
trap 'rm -rf "${out}"' EXIT
export BR2_EXTERNAL_EXTRA="${repo}/power-pilot"

cd "${dir}"
for defconfig in $(jq -r '.[].defconfig' "${repo}/boards.json"); do
    make O="${out}/${defconfig}" "${defconfig}_defconfig" > "${out}/log" 2>&1 || { cat "${out}/log"; exit 1; }
    "${repo}/scripts/configure.sh" "${out}/${defconfig}/.config" > "${out}/log" 2>&1 \
        || { cat "${out}/log"; exit 1; }
    [ "$(grep -c '^ok BR2_' "${out}/log")" = "$(grep -c '^BR2_' "${repo}/power-pilot/power-pilot.config")" ] || { cat "${out}/log"; exit 1; }
    # The board and machine in our own list must be upstream's
    machine=$(sed -n 's/^BR2_PACKAGE_HASSIO_MACHINE="\(.*\)"$/\1/p' "${out}/${defconfig}/.config")
    [ "${machine}" = "$(jq -r --arg d "${defconfig}" '.[] | select(.defconfig == $d) | .machine' "${repo}/boards.json")" ] \
        || { echo "not ok - ${defconfig}: boards.json has another machine than ${machine}"; exit 1; }
    echo "ok - ${defconfig}"
done

version=$(sed -n 's/^HA_CLI_VERSION = //p' buildroot-external/package/ha-cli/ha-cli.mk)
mkdir "${out}/cli"
curl -fsSL --retry 3 "https://codeload.github.com/home-assistant/cli/tar.gz/refs/tags/${version}" | tar -xz --strip-components 1 -C "${out}/cli"
"${repo}/power-pilot/scripts/brand-cli.sh" "${out}/cli"
if command -v go > /dev/null; then
    (cd "${out}/cli" && GOFLAGS=-buildvcs=false go build -o "${out}/ha" .)
    grep -q "The Power Pilot CLI" <("${out}/ha" --help)
fi
echo "ok - CLI ${version}"
