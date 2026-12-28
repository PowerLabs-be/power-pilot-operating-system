#!/bin/bash
# Get the pinned Home Assistant OS source and add our fixes and settings.
# Usage: scripts/prepare-upstream.sh <directory> [version suffix]
#   version suffix: replaces upstream's, for example dev1767225600
# Prints the resulting version as the last line.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
dir="${1:?usage: $0 <directory> [version suffix]}"
suffix="${2-}"
# shellcheck source=../upstream.env
. "${repo}/upstream.env"

fail() { echo "ERROR: prepare-upstream.sh: $*" >&2; exit 1; }
# anchor FILE LINE: LINE must be in FILE exactly once
anchor() {
    [ "$(grep -cxF -- "$2" "${dir}/$1")" = 1 ] || fail "'$2' is not (or not once) in $1, upstream changed it"
}

# ---- Source ------------------------------------------------------------------
if [ ! -e "${dir}/.git" ]; then
    git init --quiet "${dir}"
    git -C "${dir}" remote add origin "${UPSTREAM_URL:-https://github.com/${UPSTREAM_REPO}}"
fi
git -C "${dir}" cat-file -e "${UPSTREAM_SHA}^{commit}" 2> /dev/null \
    || git -C "${dir}" fetch --quiet --filter=blob:none origin "refs/tags/${UPSTREAM_TAG}:refs/tags/${UPSTREAM_TAG}"
# A tag can be moved, a commit can't
actual=$(git -C "${dir}" rev-parse "refs/tags/${UPSTREAM_TAG}^{commit}")
[ "${actual}" = "${UPSTREAM_SHA}" ] || fail "tag ${UPSTREAM_TAG} is ${actual}, upstream.env says ${UPSTREAM_SHA}"
git -C "${dir}" checkout --quiet --force --detach "${UPSTREAM_SHA}"
git -C "${dir}" submodule update --quiet --init --depth 1

# ---- Our own fixes -----------------------------------------------------------
while IFS= read -r fix; do
    name="${fix##*/}"
    [[ "${name}" == *.patch ]] || fail "${name} in fixes/ is not a .patch file"
    # git skips a change in a submodule without a word
    ! grep -qE '^diff --git a/buildroot[/ ]' "${fix}" \
        || fail "${name} changes buildroot/, that is another repository. A change of a program or the kernel goes in power-pilot/patches/, see README.md"
    grep -qE '^diff --git a/(buildroot-external/|scripts/|Dockerfile |Makefile )' "${fix}" \
        || fail "${name} changes nothing that is used to build the system"
    # --index: a file that a fix adds goes away with the next checkout
    git -C "${dir}" apply --index "${fix}" || fail "${name} does not fit on ${UPSTREAM_TAG}. What to do: ./fixes.sh check"
    echo "applied ${name}"
done < <(find "${repo}/fixes" -type f ! -name config.sh ! -name '.*' | LC_ALL=C sort)

# ---- Is upstream still what the additions were written for? ------------------
anchor buildroot-external/meta 'HAOS_NAME="Home Assistant OS"'
anchor buildroot-external/meta 'HAOS_ID="haos"'
anchor buildroot-external/package/hassio/Config.in 'config BR2_PACKAGE_HASSIO_VERSION_URL'
anchor buildroot-external/scripts/rauc.sh 'RAUC_KEYRING="${RAUC_KEYRING:-}"'
# The texts that post-build.sh replaces, an hour and a half into the build
anchor buildroot-external/scripts/post-build.sh '    echo "HOME_URL=https://www.home-assistant.io/"'
for file in ha haos-cli ha-cli@.service; do
    grep -qF 'Home Assistant CLI' "${dir}/buildroot-external/package/ha-cli/${file}" || fail "no 'Home Assistant CLI' in package/ha-cli/${file}"
done
grep -qF 'keyring = "${TARGET_DIR}/etc/rauc/keyring.pem"' "${dir}"/buildroot-external/genimage/image-raucb-*.cfg \
    || fail "genimage no longer checks bundles against the target keyring, look at power-pilot/scripts/pre-image.sh"

# ---- Settings ----------------------------------------------------------------
meta="${dir}/buildroot-external/meta"
cat "${repo}/power-pilot/meta.append" >> "${meta}"
upstream_suffix=$(. "${meta}" && echo "${VERSION_SUFFIX}")
if [ -n "${suffix}" ]; then
    echo "VERSION_SUFFIX=\"${suffix}\"" >> "${meta}"
elif [ -n "${RESPIN}" ]; then
    [[ "${RESPIN}" =~ ^[1-9][0-9]?$ ]] || fail "RESPIN is '${RESPIN}', it must be 1 to 99"
    # The Supervisor can't read 19.0.rc1.1, and says 19.0.rc1.post1 is newer than 19.0
    [ -z "${upstream_suffix}" ] || RESPIN="${upstream_suffix}$(printf '%02d' "${RESPIN}")"
    echo "VERSION_SUFFIX=\"${RESPIN}\"" >> "${meta}"
fi

# The name shown when the OVA is imported. Anything else in there stays.
ovf=buildroot-external/board/pc/ova/home-assistant.ovf
anchor "${ovf}" '    <Name>Home Assistant</Name>'
anchor "${ovf}" '      <Product>Home Assistant Operating System</Product>'
anchor "${ovf}" '      <ProductUrl>https://www.home-assistant.io</ProductUrl>'
url=$(. "${meta}" && echo "${PP_HOME_URL}")
sed -e 's|>Home Assistant<|>Power Pilot<|; s|name="Home Assistant"|name="Power Pilot"|' \
    -e 's|<Product>.*</Product>|<Product>Power Pilot OS</Product>|' \
    -e "s|<ProductUrl>.*</ProductUrl>|<ProductUrl>${url}</ProductUrl>|" \
    "${dir}/${ovf}" > "${dir}/${ovf}.new"
mv "${dir}/${ovf}.new" "${dir}/${ovf}"
! grep -n 'Home Assistant' "${dir}/${ovf}" || fail "${ovf} still carries the old name"

(
    . "${meta}"
    . "${dir}/buildroot-external/scripts/name.sh"
    haos_version
)
