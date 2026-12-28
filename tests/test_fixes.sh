#!/bin/bash
# Can we still add fixes of our own? Tries every way with a throwaway fix in a
# copy of this repository, so it is known to work on the day we need one.
# Needs Docker. Usage: tests/test_fixes.sh <directory made by scripts/prepare-upstream.sh>
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
upstream=$(cd "${1:?usage: $0 <prepared upstream directory>}" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "${tmp}"' EXIT
mkdir "${tmp}/repo" "${tmp}/signing"
(cd "${repo}" && git ls-files -co --exclude-standard | tar -cf - -T -) | tar -xf - -C "${tmp}/repo"
cp -R "${upstream}" "${tmp}/repo/os"
cd "${tmp}/repo"
. ./upstream.env

export UPSTREAM_URL="file://${tmp}/repo/os" PP_SIGNING="${tmp}/signing"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
log="${tmp}/log"

fail() { echo "not ok - $*"; tail -n 30 "${log}"; exit 1; }
# works NAME COMMAND..., stops NAME TEXT COMMAND...: it must fail and say TEXT
works() { local name="$1"; shift; "$@" > "${log}" 2>&1 || fail "${name}"; echo "ok - ${name}"; }
stops() {
    local name="$1" text="$2"
    shift 2
    if "$@" > "${log}" 2>&1 || ! grep -qF -- "${text}" "${log}"; then fail "${name}"; fi
    echo "ok - ${name}"
}
has() { grep -qF -- "$1" "$2"; }

echo "# a fix in the source of Home Assistant OS"
file=buildroot-external/scripts/name.sh
works "open" ./fixes.sh open
# insert LINE TEXT: a comment, at a place that does not depend on what is there
insert() { awk -v n="$1" -v text="# $2" '{print} NR == n {print text}'; }
insert 10 "changed by a test" < "work/${file}" > "${tmp}/new" && cat "${tmp}/new" > "work/${file}"
echo new > work/buildroot-external/pp-test
git -C work add -A && git -C work commit --quiet -m "Own test fix"
works "save" ./fixes.sh save
fix=$(ls fixes/*-Own-test-fix.patch)
cp "${fix}" "${tmp}/good"
works "check" ./fixes.sh check
works "it is in the source" scripts/prepare-upstream.sh os dev1
works "both changes are there" eval 'has "changed by a test" "os/${file}" && [ -f os/buildroot-external/pp-test ]'
works "a second time" scripts/prepare-upstream.sh os dev1

awk '/^@@ -[1-9]/ {hunk = 1} hunk && /^ ./ {$0 = $0 " gone"; hunk = 0} {print}' "${fix}" > "${tmp}/fix" && mv "${tmp}/fix" "${fix}"
stops "one that does not fit" "does not fit on ${UPSTREAM_TAG}" scripts/prepare-upstream.sh os dev1
sed 's| a/[^ ]* b/[^ ]*$| a/buildroot/Makefile b/buildroot/Makefile|' "${fix}" > "${tmp}/fix" && mv "${tmp}/fix" "${fix}"
stops "one for Buildroot itself" "power-pilot/patches/" scripts/prepare-upstream.sh os dev1
sed 's| a/buildroot/Makefile .*| a/README.md b/README.md|' "${fix}" > "${tmp}/fix" && mv "${tmp}/fix" "${fix}"
stops "one that changes nothing in the system" "changes nothing" scripts/prepare-upstream.sh os dev1
mv "${fix}" "${fix%.patch}.diff"
stops "a file with another name" "not a .patch file" scripts/prepare-upstream.sh os dev1
rm "${fix%.patch}.diff"
works "after removing it" scripts/prepare-upstream.sh os dev1
works "nothing of it is left" eval '! has "changed by a test" "os/${file}" && [ ! -e os/buildroot-external/pp-test ]'

echo "# a new version of Home Assistant OS that changes the same file"
cp "${tmp}/good" "${fix}"
next="${UPSTREAM_TAG%%.*}.99"
# Above our change, so git would still take the fix as it is and could put it in the wrong place
blob=$(git -C os show "${UPSTREAM_TAG}:${file}" | insert 2 "new" | git -C os hash-object -w --stdin)
export GIT_INDEX_FILE="${tmp}/index"
git -C os read-tree "${UPSTREAM_TAG}" && git -C os update-index --cacheinfo "100644,${blob},${file}"
git -C os tag "${next}" "$(git -C os commit-tree -p "${UPSTREAM_TAG}^{commit}" -m next "$(git -C os write-tree)")"
unset GIT_INDEX_FILE
cp upstream.env "${tmp}/before"
stops "says which fix has to move" "moved:" scripts/bump-upstream.sh "${next}"
works "and changes nothing" cmp upstream.env "${tmp}/before"
works "update" ./fixes.sh update "${next}"
works "save" ./fixes.sh save
works "now it goes" scripts/bump-upstream.sh "${next}"
works "with the new version" has "UPSTREAM_TAG=${next}" upstream.env
cp "${tmp}/before" upstream.env
rm fixes/*-Own-test-fix.patch

echo "# the number of a rebuild"
respin() { sed "s/^RESPIN=.*/RESPIN=$1/" "${tmp}/before" > upstream.env; }
expected="${UPSTREAM_TAG}.1"
[[ "${UPSTREAM_TAG}" != *.rc* ]] || expected="${UPSTREAM_TAG}01"
respin 1
works "RESPIN=1 makes ${expected}" eval '[ "$(scripts/prepare-upstream.sh os | tail -n 1)" = "${expected}" ]'
respin one
stops "RESPIN must be a number" "must be 1 to 99" scripts/prepare-upstream.sh os
for tag in "${next}.rc1" "${next}.rc2"; do git -C os tag "${tag}" "${next}"; done
sed "s/^UPSTREAM_TAG=.*/UPSTREAM_TAG=${next}.rc1/; s/^RESPIN=.*/RESPIN=2/" "${tmp}/before" > upstream.env
works "to the next release candidate" scripts/bump-upstream.sh "${next}.rc2"
works "it gets a number too, or devices would see an older version" grep -qx RESPIN=1 upstream.env
works "to the final release" scripts/bump-upstream.sh "${next}"
works "that one does not need it" grep -qx RESPIN= upstream.env
cp "${tmp}/before" upstream.env
works "back to normal" scripts/prepare-upstream.sh os dev1

echo "# options for the kernel"
kernel() { printf '%s\n' "$@" > "${tmp}/ours"; power-pilot/scripts/check-kernel-config.sh "${tmp}/config" power-pilot/kernel.config "${tmp}/ours"; }
printf 'CONFIG_A=y\nCONFIG_B=m\n# CONFIG_C is not set\nCONFIG_LONG_A="x"\n' > "${tmp}/config"
works "arrived" kernel "# a comment" CONFIG_A=y CONFIG_B=m "# CONFIG_C is not set" "# CONFIG_D is not set" 'CONFIG_LONG_A="x"'
stops "unknown option" "this kernel has: no CONFIG_D" kernel CONFIG_D=y
stops "another value" "this kernel has: CONFIG_B=m" kernel CONFIG_B=y
stops "needs another option" "this kernel has: # CONFIG_C is not set" kernel CONFIG_A=y CONFIG_C=m
stops "still on" "this kernel has: CONFIG_A=y" kernel "# CONFIG_A is not set"

echo "# patches, options and packages for Buildroot"
# Docker on a Mac can show the old size of a file that is written again, a new file is fine
write() { cat > "${tmp}/new" && mv "${tmp}/new" "$1"; }
only() { jq --arg ids "$1" 'map(select(.id | IN($ids | split(" ")[])))' "${repo}/boards.json" | write boards.json; } # saves time
only "ova green"
patch() { printf -- '--- /dev/null\n+++ b/%s\n@@ -0,0 +1 @@\n+test\n' "$2" > "power-pilot/$1"; }
mkdir -p power-pilot/patches/pigz power-pilot/patches-green/pigz power-pilot/package/pp-test
patch patches/pigz/0001-test.patch PP_TEST
patch patches-green/pigz/0001-test-green.patch PP_TEST_GREEN
echo "CONFIG_PP_TEST=y" > power-pilot/kernel-green.config
echo 'source "$BR2_EXTERNAL_POWERPILOT_PATH/package/pp-test/Config.in"' >> power-pilot/Config.in
printf 'config BR2_PACKAGE_PP_TEST\n\tbool "pp-test"\n' > power-pilot/package/pp-test/Config.in
printf 'PP_TEST_VERSION = 1\nPP_TEST_SOURCE =\n$(eval $(generic-package))\n' > power-pilot/package/pp-test/pp-test.mk
cat >> power-pilot/power-pilot.config << 'EOF'
BR2_PACKAGE_PP_TEST=y
[green] BR2_PACKAGE_NANO=y
[green] BR2_GLOBAL_PATCH_DIR+="$(BR2_EXTERNAL_POWERPILOT_PATH)/patches-green"
[green] BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES+="$(BR2_EXTERNAL_POWERPILOT_PATH)/kernel-green.config"
EOF
cp power-pilot/power-pilot.config "${tmp}/settings"
configure() { scripts/builder.sh os bash -euc "make $1_defconfig && /pp/scripts/configure.sh"; }
has_line() { grep -qE -- "$1" os/output/.config; }
works "configure the board ova" configure ova
works "it has upstream's patches and then ours" has_line '^BR2_GLOBAL_PATCH_DIR=.*HAOS_PATH\)/patches .*POWERPILOT_PATH\)/patches"$'
works "and the same for the kernel options" has_line '^BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES=.*/haos.config .*POWERPILOT_PATH\)/kernel.config"$'
works "our package is on" has_line '^BR2_PACKAGE_PP_TEST=y$'
works "the one for green is not" has_line '^# BR2_PACKAGE_NANO is not set$'
works "configure the board green" configure green
works "it also has its own patches" has_line '^BR2_GLOBAL_PATCH_DIR=.*/green/patches .*POWERPILOT_PATH\)/patches .*/patches-green"$'
works "and kernel options" has_line '^BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES=.*/green/kernel.config .*POWERPILOT_PATH\)/kernel.config .*/kernel-green.config"$'
works "and package" has_line '^BR2_PACKAGE_NANO=y$'

boards() { scripts/builder.sh os /pp/tests/test_config.sh; }
works "Buildroot applies the patches" boards
only green
patch patches/pigz/0002-readme.patch README
stops "one that does not fit" "a patch for pigz does not fit" boards
mkdir power-pilot/patches/pigs && mv power-pilot/patches/pigz/0002-readme.patch power-pilot/patches/pigs/
stops "one for a package that does not exist" "patches/pigs/0002-readme.patch is used by no board" boards
rm -r power-pilot/patches/pigs
mkdir power-pilot/patches/hassio && patch patches/hassio/0001-test.patch PP_TEST
stops "one that Buildroot skips" "patches/hassio/0001-test.patch is used by no board" boards
rm -r power-pilot/patches/hassio
{ cat "${tmp}/settings"; echo "[blue] BR2_PACKAGE_NANO=y"; } | write power-pilot/power-pilot.config
stops "a board that does not exist" "no board 'blue'" boards
{ cat "${tmp}/settings"; echo "BR2_PACKAGE_NO_SUCH_THING=y"; } | write power-pilot/power-pilot.config
stops "a package that does not exist" "lost by olddefconfig on green: BR2_PACKAGE_NO_SUCH_THING=y" boards
grep -v PP_TEST "${tmp}/settings" | write power-pilot/power-pilot.config
stops "a package that is not switched on" "package/pp-test is used by no board" boards
write power-pilot/power-pilot.config < "${tmp}/settings"
cp os/buildroot-external/rootfs-overlay/etc/fstab power-pilot/rootfs-overlay/etc/
stops "a copy of an upstream file" "with a fix" boards
