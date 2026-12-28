#!/bin/bash
# Open a finished update bundle and check what a device would get.
# Usage: scripts/check-bundle.sh <bundle.raucb> <CA of its signature> <keyring.pem> <board> <version>
#   keyring.pem: the one CA the system in the bundle must trust
# Needs rauc, squashfs-tools and erofs-utils 1.8 or newer (zstd).
set -euo pipefail

bundle="${1:?usage: $0 <bundle.raucb> <CA of its signature> <keyring.pem> <board> <version>}"
signer="${2:?}" keyring="${3:?}" board="${4:?}" version="${5:?}"
tmp=$(mktemp -d)
trap 'rm -rf "${tmp}"' EXIT

fail() { echo "ERROR: $(basename "${bundle}"): $*" >&2; exit 1; }
is() { [ "$2" = "$3" ] || fail "$1 is '$2', expected '$3'"; }

info=$(rauc --keyring="${signer}" info --output-format=shell "${bundle}" 2> "${tmp}/log") \
    || { cat "${tmp}/log" >&2; fail "not signed by ${signer}"; }
is compatible "$(sed -n "s/^RAUC_MF_COMPATIBLE='\{0,1\}\([^']*\)'\{0,1\}$/\1/p" <<< "${info}")" "haos-${board}"
is version "$(sed -n "s/^RAUC_MF_VERSION='\{0,1\}\([^']*\)'\{0,1\}$/\1/p" <<< "${info}")" "${version}"

unsquashfs -quiet -no-progress -d "${tmp}/bundle" "${bundle}" rootfs.img > /dev/null
rootfs="${tmp}/bundle/rootfs.img"
# dump.erofs says 0 for a file that does not exist, but then prints nothing
dump.erofs --cat --path=/etc/rauc/keyring.pem "${rootfs}" > "${tmp}/keyring.pem"
dump.erofs --cat --path=/usr/lib/os-release "${rootfs}" > "${tmp}/os-release"
service=$(dump.erofs --path=/etc/systemd/system/multi-user.target.wants/power-pilot-adopt.service "${rootfs}" 2>&1)

cmp "${tmp}/keyring.pem" "${keyring}" || fail "the system trusts another CA than ${keyring}"
os_release() { sed -n "s/^$1=\"\{0,1\}\([^\"]*\)\"\{0,1\}$/\1/p" "${tmp}/os-release"; }
is ID "$(os_release ID)" haos
is NAME "$(os_release NAME)" "Power Pilot OS"
is VERSION_ID "$(os_release VERSION_ID)" "${version}"
# The Supervisor takes the product and the version from here
[[ "$(os_release CPE_NAME)" == cpe:2.3:o:*:haos:"${version}":* ]] || fail "CPE_NAME is '$(os_release CPE_NAME)'"
is VARIANT_ID "$(os_release VARIANT_ID)" "${board}"
[ -n "$(os_release SUPERVISOR_VERSION_URL)" ] || fail "SUPERVISOR_VERSION_URL is missing"
[[ "${service}" == *symlink* ]] || fail "power-pilot-adopt is not enabled"
echo "ok $(basename "${bundle}"): $(os_release PRETTY_NAME), haos-${board}, trusts only $(openssl x509 -in "${keyring}" -noout -subject | sed 's/^subject= *//')"
