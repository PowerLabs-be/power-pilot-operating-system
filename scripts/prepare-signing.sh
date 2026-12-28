#!/bin/bash
# Make the directory with signing material for one build:
#   key.pem, cert.pem  throwaway, never leave the machine that builds
#   ca.pem             the throwaway CA, to install the bundle in a test
#   keyring.pem        the CA the built system trusts for its next updates
# Usage: scripts/prepare-signing.sh <directory> [--release]
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
dir="${1:?usage: $0 <directory> [--release]}"
ours="${repo}/power-pilot/pki/keyring.pem"

if [ ! -f "${ours}" ] && [ "${2-}" = --release ]; then
    echo "::error::power-pilot/pki/keyring.pem is missing, make it first: pki/README.md" >&2
    exit 1
fi
"${repo}/pki/create-pki.sh" throwaway "${dir}"
if [ -f "${ours}" ]; then
    cp "${ours}" "${dir}/keyring.pem"
else
    echo "::warning::power-pilot/pki/keyring.pem is missing. This build trusts a throwaway CA and can't be updated later."
    cp "${dir}/ca.pem" "${dir}/keyring.pem"
fi
chmod 644 "${dir}/keyring.pem"
