#!/bin/bash
# Replace the throwaway signature of an update bundle by the real one. The
# content is not touched. Also used to sign old bundles again with a new
# certificate. Needs rauc 1.8 or newer.
# Usage: scripts/sign-bundle.sh <in.raucb> <CA of the old signature> <out.raucb>
#   RELEASE_CERT, RELEASE_KEY: files made by pki/create-pki.sh release
#   SIGNING_ROOT: the root of that certificate (default power-pilot/pki/keyring.pem)
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
in="${1:?usage: $0 <in.raucb> <CA of the old signature> <out.raucb>}"
old_ca="${2:?}"
out="${3:?}"
cert="${RELEASE_CERT:?}"
key="${RELEASE_KEY:?}"
keyring="${SIGNING_ROOT:-${repo}/power-pilot/pki/keyring.pem}"

# The manifest holds the hash of everything in the bundle
content() { rauc --keyring="$1" info --output-format=shell "$2" 2> /dev/null | grep '^RAUC_MF_HASH='; }

content=$(content "${old_ca}" "${in}") || { echo "ERROR: ${in} is not signed by ${old_ca}" >&2; exit 1; }
rauc resign --keyring="${old_ca}" --signing-keyring="${keyring}" --cert="${cert}" --key="${key}" "${in}" "${out}"

# Look at it the way a device does: with our own CA only
[ "$(content "${keyring}" "${out}")" = "${content}" ] \
    || { echo "ERROR: ${out} is not accepted by ${keyring}, or its content changed" >&2; rm -f "${out}"; exit 1; }
echo "Signed ${out}, ${content}"
