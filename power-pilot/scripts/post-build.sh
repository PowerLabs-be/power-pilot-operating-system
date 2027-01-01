#!/bin/bash
# Runs after upstream's post-build.sh, with the same arguments. Changes the few
# texts that have no setting, and stops the build when something we depend on is
# not what we expect. $1 = target directory, $2 = board directory.
# shellcheck disable=SC1090,SC1091
set -euo pipefail

. "${BR2_EXTERNAL_HAOS_PATH}/meta"
. "${2:?board directory missing}/meta"

T="${TARGET_DIR:?}"
OS_RELEASE="${T}/usr/lib/os-release"

fail() { echo "ERROR: Power Pilot post-build: $*" >&2; exit 1; }
setting() { sed -n "s|^$1=\"\(.*\)\"\$|\1|p" "${BR2_CONFIG}"; }

# replace FILE OLD NEW: OLD must be there, as plain text
replace() {
    grep -qF -- "$2" "$1" || fail "'$2' not found in ${1#"${T}"}, upstream changed it"
    OLD="$2" NEW="$3" perl -pi -e 's/\Q$ENV{OLD}\E/$ENV{NEW}/g' "$1"
}

# ---- Texts -------------------------------------------------------------------
if ! grep -qxF "HOME_URL=${PP_HOME_URL}" "${OS_RELEASE}"; then
    replace "${OS_RELEASE}" "HOME_URL=https://www.home-assistant.io/" "HOME_URL=${PP_HOME_URL}"
fi
for file in usr/sbin/haos-cli usr/bin/ha usr/lib/systemd/system/ha-cli@.service; do
    # The target directory is reused by a second "make"
    grep -qF "Power Pilot CLI" "${T}/${file}" || replace "${T}/${file}" "Home Assistant CLI" "Power Pilot CLI"
done

# ---- Image names for power-pilot-adopt ---------------------------------------
version_json=("${BUILD_DIR}"/hassio-*/version.json)
[ -f "${version_json[0]}" ] || fail "no version file in ${BUILD_DIR}/hassio-*"
mkdir -p "${T}/usr/lib/power-pilot"
# The same fields as upstream's create-data-partition.sh puts in updater.json
jq -e '{supervisor, image: (.images
        | {homeassistant: .core, supervisor, cli, dns, audio, observer, multicast}
        | with_entries(select(.value != null)))}' \
    "${version_json[0]}" > "${T}/usr/lib/power-pilot/seed.json"

# ---- Trust only our own CA ---------------------------------------------------
# rauc.sh adds the build's certificate when the keyring does not know it
cp "${RAUC_KEYRING}" "${T}/etc/rauc/keyring.pem"

# ---- Checks ------------------------------------------------------------------
(
    unset ID NAME HOME_URL VARIANT_ID SUPERVISOR_IMAGE SUPERVISOR_VERSION_URL
    . "${OS_RELEASE}"
    [ "${ID}" = haos ] || fail "ID is '${ID}', it must stay 'haos'"
    [ "${NAME}" = "Power Pilot OS" ] || fail "NAME is '${NAME}'"
    [ "${VARIANT_ID}" = "${BOARD_ID}" ] || fail "VARIANT_ID is '${VARIANT_ID}'"
    [ -n "${SUPERVISOR_VERSION_URL:-}" ] || fail "SUPERVISOR_VERSION_URL is missing, the device would follow Home Assistant"
    [ "${SUPERVISOR_VERSION_URL}" = "$(setting BR2_PACKAGE_HASSIO_VERSION_URL)" ] || fail "SUPERVISOR_VERSION_URL is '${SUPERVISOR_VERSION_URL}'"
    case "${SUPERVISOR_IMAGE}" in
        "ghcr.io/home-assistant/${SUPERVISOR_ARCH}-hassio-supervisor" | "ghcr.io/powerlabs-be/${SUPERVISOR_ARCH}-power-pilot-supervisor") ;;
        *) fail "SUPERVISOR_IMAGE is '${SUPERVISOR_IMAGE}', it must be the official one or ours" ;;
    esac
)
grep -qx "compatible=haos-${BOARD_ID}" "${T}/etc/rauc/system.conf" || fail "RAUC compatible is not haos-${BOARD_ID}"
[ "$(grep -c 'BEGIN CERTIFICATE' "${T}/etc/rauc/keyring.pem")" = 1 ] || fail "the keyring must hold exactly one CA"

adopt="${T}/usr/libexec/power-pilot-adopt"
[ -x "${adopt}" ] || fail "power-pilot-adopt is missing or not executable"
[ -L "${T}/etc/systemd/system/multi-user.target.wants/power-pilot-adopt.service" ] || fail "power-pilot-adopt.service is not enabled"
[ -f "${T}/usr/lib/systemd/system/haos-supervisor.service" ] || fail "haos-supervisor.service is gone, power-pilot-adopt runs before it"

# Take the minimum version and the comparison from power-pilot-adopt itself
eval "$(sed -n -e '/^MIN_SUPERVISOR=/p' -e '/^vercmp() {$/,/^}$/p' "${adopt}")"
supervisor=$(jq -er .supervisor "${T}/usr/lib/power-pilot/seed.json")
vercmp "${supervisor}" ge "${MIN_SUPERVISOR:?}" \
    || fail "our version file names Supervisor ${supervisor}, it must be ${MIN_SUPERVISOR} or newer"
jq -e '.image.homeassistant | startswith("ghcr.io/home-assistant/") | not' "${T}/usr/lib/power-pilot/seed.json" > /dev/null \
    || fail "our version file names the Home Assistant Core image"

# Upstream's post-build.sh cleans up: usr/lib/modules-load.d, etc/init.d, some firmware
for overlay in $(setting BR2_ROOTFS_OVERLAY); do
    [[ "${overlay}" == '$(BR2_EXTERNAL_POWERPILOT_PATH)'/* ]] || continue
    overlay="${BR2_EXTERNAL_POWERPILOT_PATH}/${overlay#*/}"
    while IFS= read -r file; do
        cmp -s "${overlay}/${file}" "${T}/${file}" || fail "${file} of ${overlay} is gone or changed, choose another place for it"
    done < <(cd "${overlay}" && find . -type f)
done

grep -qF "Welcome to the Power Pilot command line interface." "${T}/usr/libexec/ha" || fail "the CLI still has the old banner"
grep -qxF "$(setting BR2_TARGET_GENERIC_ISSUE)" "${T}/etc/issue" || fail "/etc/issue is not ours"
hostname=$(setting BR2_TARGET_GENERIC_HOSTNAME)
grep -qxF "${hostname}" "${T}/etc/hostname" || fail "/etc/hostname is not ${hostname}"
grep -qE "^127\.0\.1\.1[[:space:]]+${hostname}\$" "${T}/etc/hosts" || fail "/etc/hosts does not have ${hostname}"
# Only then does a device that moved keep its address
grep -qF "if [ ! -f /mnt/overlay/etc/hostname ]; then" "${T}/usr/libexec/haos-overlay" \
    || fail "haos-overlay changed, does a device that moved still keep its own name?"
"${BR2_EXTERNAL_POWERPILOT_PATH}/scripts/old-name.sh" "${BOARD_NAME}" \
    "${OS_RELEASE}" "${T}/etc/issue" "${T}/usr/sbin/haos-cli" "${T}/usr/bin/ha" \
    || fail "the lines above still carry the old name"
grep -q "Power Pilot OS" "${T}/etc/motd" || fail "/etc/motd is not ours"

echo "Power Pilot post-build: all checks passed"
