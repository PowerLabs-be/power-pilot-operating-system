#!/bin/bash
# Do our settings and patches still fit the pinned upstream? Resolves the
# configuration of every board with the real Buildroot, no build. Our patches are
# applied for real, and one that no board uses is an error: Buildroot itself
# skips it without a word. Runs in the build container:
#   scripts/builder.sh os /pp/tests/test_config.sh
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
ours="${repo}/power-pilot"
out=$(mktemp -d)
trap 'rm -rf "${out}"' EXIT

fail() { echo "not ok - $*"; exit 1; }
# quiet COMMAND...: show the output only when it fails
quiet() { "$@" > "${out}/log" 2>&1 || { tail -n 40 "${out}/log"; return 1; }; }

touch "${out}/applied" "${out}/packages" "${out}/patched"
for defconfig in $(jq -r '.[].defconfig' "${repo}/boards.json"); do
    O="${out}/${defconfig}"
    quiet make O="${O}" "${defconfig}_defconfig" || fail "${defconfig}: no such board"
    quiet "${repo}/scripts/configure.sh" "${O}/.config" || fail "${defconfig}: settings"
    # The board and machine in our own list must be upstream's
    machine=$(sed -n 's/^BR2_PACKAGE_HASSIO_MACHINE="\(.*\)"$/\1/p' "${O}/.config")
    [ "${machine}" = "$(jq -r --arg d "${defconfig}" '.[] | select(.defconfig == $d) | .machine' "${repo}/boards.json")" ] \
        || fail "${defconfig}: boards.json has another machine than ${machine}"

    make -s O="${O}" show-info > "${out}/info.json"
    jq -r 'keys[]' "${out}/info.json" >> "${out}/packages"
    for package in $(jq -r --arg ours "${ours}/" 'to_entries[] | select(any(.value.patches[]?; startswith($ours))) | .key' "${out}/info.json"); do
        # Boards share most sources, one time is enough
        source=$(jq -c --arg p "${package}" '.[$p] | [$p, .downloads, .patches]' "${out}/info.json")
        ! grep -qxF -- "${source}" "${out}/patched" || continue
        echo "${source}" >> "${out}/patched"
        echo "# ${defconfig}: patching ${package}"
        quiet make O="${O}" "${package}-patch" || fail "${defconfig}: a patch for ${package} does not fit"
        cat "${O}/build"/*/.applied_patches_list >> "${out}/applied" 2> /dev/null || true
    done
    rm -rf "${O}"
    echo "ok - ${defconfig}"
done

while IFS= read -r file; do
    grep -qxF -- "${file}" "${out}/applied" || fail "${file#"${repo}/"} is used by no board. Is it in patches/<name of the package>/, and does its name end in .patch?"
done < <(find "${ours}"/patches* -type f ! -name README.md ! -name '.*')
for dir in "${ours}"/package/*/; do
    name=$(basename "${dir}")
    [ ! -d "${dir}" ] || grep -qxF -- "${name}" "${out}/packages" || fail "package/${name} is used by no board. Is it in Config.in and in power-pilot.config?"
done
echo "ok - our patches and packages are used"

# A copy of an upstream file would hide every later change of upstream
while IFS= read -r file; do
    for copy in buildroot-external/{,board/*/,board/*/*/}rootfs-overlay/"${file}"; do
        [ ! -e "${copy}" ] || fail "${file} in our rootfs-overlay replaces ${copy}. Change that one with a fix, see README.md"
    done
done < <(cd "${ours}" && find rootfs-overlay* -type f | cut -d / -f 2- | grep -vx etc/motd)
echo "ok - no copies of upstream files"
