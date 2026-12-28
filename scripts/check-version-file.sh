#!/bin/bash
# The build takes the Supervisor and the first-boot page from our version file,
# an hour and a half after it starts. Look before that. Also a good test of the
# file itself. Usage: scripts/check-version-file.sh <board>...
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
url=$(sed -n 's/^BR2_PACKAGE_HASSIO_VERSION_URL="\(.*\)"$/\1/p' "${repo}/power-pilot/power-pilot.config")
url="${VERSION_FILE_URL:-${url/\{channel\}/stable}}"
eval "$(sed -n -e '/^MIN_SUPERVISOR=/p' -e '/^vercmp() {$/,/^}$/p' "${repo}/power-pilot/rootfs-overlay/usr/libexec/power-pilot-adopt")"

problems=0
problem() { echo "::error::${url}: $*"; problems=$((problems + 1)); }
versions=$(curl -fsSL --retry 3 "${url}") || { problem "can't be downloaded"; exit 1; }
field() { jq -r --arg m "${machine-}" "$1 // \"\"" <<< "${versions}"; }
exists() { docker manifest inspect "$1" > /dev/null 2>&1 || problem "image $1 can't be pulled"; }

[ "$(field .channel)" = stable ] || problem "no version file for the stable channel"
supervisor=$(field .supervisor)
vercmp "${supervisor}" ge "${MIN_SUPERVISOR:?}" || problem "Supervisor '${supervisor}' is older than ${MIN_SUPERVISOR}"
case "$(field .images.supervisor)" in
    "ghcr.io/home-assistant/{arch}-hassio-supervisor" | "ghcr.io/powerlabs-be/{arch}-power-pilot-supervisor") ;;
    *) problem "the Supervisor image must be the official one or ours, not '$(field .images.supervisor)'" ;;
esac

# pp-migrate.sh reads there which versions we took back
curl -fsSL --retry 3 "${url%/*}/power-pilot.json" | jq -e 'all(.withdrawn.core, .withdrawn.os; type == "array")' > /dev/null \
    || problem "power-pilot.json next to it has no list of withdrawn Core and OS versions"

for board in "$@"; do
    machine=$(jq -r --arg b "${board}" '.[] | select(.id == $b) | .machine' "${repo}/boards.json")
    arch=$(jq -r --arg b "${board}" '.[] | select(.id == $b) | .arch' "${repo}/boards.json")
    core=$(field '.homeassistant[$m]')
    [ -n "${core}" ] || problem "no Core version for ${machine}"
    image=$(field .images.core)
    image="${image/\{machine\}/${machine}}"
    exists "${image}:landingpage"
    exists "${image}:${core}"
    for name in supervisor dns audio observer; do
        image=$(field ".images.${name}")
        exists "${image/\{arch\}/${arch}}:$(field ".${name}")"
    done
done
[ "${problems}" = 0 ] || exit 1
echo "${url} is fine for: $*"
