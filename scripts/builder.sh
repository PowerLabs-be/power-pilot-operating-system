#!/bin/bash
# Run a command in upstream's build container.
# Usage: scripts/builder.sh <prepared upstream directory> <command...>
#   PP_IMAGE     build container (default pp-haos-builder, made when missing)
#   PP_SIGNING   directory with the throwaway key.pem and cert.pem
#   PP_CACHE     download and compiler cache
#   PP_OUTPUT    Buildroot output directory
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
dir=$(cd "${1:?usage: $0 <upstream directory> <command...>}" && pwd)
shift
image="${PP_IMAGE:-pp-haos-builder}"
cache="${PP_CACHE:-${HOME}/power-pilot-os-cache}"
output="${PP_OUTPUT:-${dir}/output}"
signing="${PP_SIGNING:?create a throwaway key with: pki/create-pki.sh throwaway <directory>}"
mkdir -p "${cache}" "${output}"

docker image inspect "${image}" > /dev/null 2>&1 || docker build -t "${image}" "${dir}"

# /pp is baked into the .config and meta, upstream needs its source on /build
exec docker run --rm --privileged \
    -e BUILDER_UID="$(id -u)" -e BUILDER_GID="$(id -g)" \
    -e BR2_EXTERNAL_EXTRA=/pp/power-pilot \
    -v "${dir}:/build" -v "${cache}:/cache" -v "${output}:/build/output" \
    -v "${repo}:/pp:ro" -v "$(cd "${signing}" && pwd):/signing:ro" \
    "${image}" "$@"
