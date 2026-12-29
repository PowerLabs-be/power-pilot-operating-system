#!/bin/sh
# shellcheck disable=SC1091
# ==============================================================================
# Turn a running Home Assistant OS into Power Pilot OS, with all integrations,
# history and apps in place. Run it as root on the host itself (type "login" at
# the "ha >" prompt of the console, or SSH on port 22222), not in an app.
#
#   sh pp-migrate.sh --check     look only, change nothing
#   sh pp-migrate.sh             check, ask, install
#   sh pp-migrate.sh --yes       do not ask (the backup is then your own care)
#
# Power Pilot OS goes in the system slot that is not in use. The running system
# and the data partition are not changed; Home Assistant OS stays in its own
# slot. Way back: https://github.com/PowerLabs-be/power-pilot-operating-system/blob/power-pilot/docs/WAY-BACK.md
# ==============================================================================
set -eu
# shellcheck disable=SC3040
set -o pipefail

# Filled in when a release is published
NEW_VERSION="${PP_VERSION:-@VERSION@}" # not VERSION: /etc/os-release sets that
CA_SHA256="${PP_CA_SHA256:-@CA_SHA256@}" # fingerprint of the Power Pilot root CA

# The PP_ variables are for tests, normal use needs none of them
RELEASE_URL="${PP_RELEASE_URL:-https://github.com/PowerLabs-be/power-pilot-operating-system/releases/download/${NEW_VERSION}}"
VERSION_URL="${PP_VERSION_URL:-https://raw.githubusercontent.com/PowerLabs-be/power-pilot-version/master/stable.json}"
MANIFEST_OPTIONS="${PP_MANIFEST_OPTIONS:-}"
ROOT="${PP_ROOT:-}"

MIN_OS="18.3"      # older versions can't start OS 19 on a Raspberry Pi 5
MIN_FREE_MB=5000   # update file, Core and Supervisor image
MIN_SUPERVISOR="2026.12.5.dev1601" # see power-pilot-adopt

DATA="${ROOT}/mnt/data/supervisor"
WORK="${ROOT}/mnt/data/power-pilot-migration"
KEYRING_DIR="${ROOT}/run/power-pilot-rauc"

check_only=false
ask=true
for arg in "$@"; do
    case "$arg" in
        --check) check_only=true ;;
        --yes) ask=false ;;
        *) sed -n '3,/^# ====/{/^# ====/d;s/^# \{0,1\}//p;}' "$0"; exit 2 ;;
    esac
done

problems=0
ok() { echo "  ok    $*"; }
problem() { echo "  STOP  $*"; problems=$((problems + 1)); }
die() { echo "STOP: $*" >&2; exit 1; }

# vercmp A lt|ge B. False when a version can't be read, such as "latest".
# The jq on the device has no regular expressions.
vercmp() {
    jq -en --arg a "$1" --arg op "$2" --arg b "$3" '
        def key: split(".")
            | [(.[0], .[1], .[2] | tonumber),
               (.[3] // "" | if . == "" then [1, 0]
                             elif startswith("dev") then [0, (ltrimstr("dev") | tonumber)]
                             else [2, tonumber] end)];
        ($a | key) as $a | ($b | key) as $b
        | if $op == "lt" then $a < $b else $a >= $b end' > /dev/null 2>&1
}

# os_ge A B: OS version A is B or newer, looking at the first two numbers only
os_ge() {
    jq -en --arg a "$1" --arg b "$2" '
        def key: split(".")[0:2] | map(tonumber); ($a | key) >= ($b | key)' > /dev/null 2>&1
}

published() {
    # Intended splitting of MANIFEST_OPTIONS
    # shellcheck disable=SC2086
    docker manifest inspect ${MANIFEST_OPTIONS} "$1" > /dev/null 2>&1
}

# Three tries, a registry sometimes lets a request time out
pull() {
    docker pull --quiet "$1" > /dev/null && return 0
    sleep 10
    docker pull --quiet "$1" > /dev/null && return 0
    sleep 30
    docker pull --quiet "$1" > /dev/null
}

# ---- Checks ------------------------------------------------------------------
[ "$(id -u)" = 0 ] || die "run this as root"
[ -r "${ROOT}/etc/os-release" ] || die "no /etc/os-release"
. "${ROOT}/etc/os-release"
[ "${ID:-}" = haos ] || die "this is not Home Assistant OS. An app or container does not work, use the console of the device itself."
[ "${NAME:-}" != "Power Pilot OS" ] || die "this is Power Pilot OS ${VERSION_ID} already. Updates are in Settings."
[ -f "${DATA}/updater.json" ] && [ -f "${DATA}/homeassistant.json" ] || die "the Supervisor data is not in ${DATA}"
case "${NEW_VERSION}${CA_SHA256}" in *@*) die "this copy has no version. Download pp-migrate.sh from a release." ;; esac

echo "Checking this device for Power Pilot OS ${NEW_VERSION}:"

if os_ge "${VERSION_ID}" "${MIN_OS}"; then
    ok "Home Assistant OS ${VERSION_ID} on ${VARIANT_ID}"
else
    problem "Home Assistant OS ${VERSION_ID} is too old. Update to ${MIN_OS} or newer first (Settings > System > Updates)."
fi
os_ge "${NEW_VERSION}" "${VERSION_ID}" || problem "Home Assistant OS ${VERSION_ID} is newer than Power Pilot OS ${NEW_VERSION}. Wait for a newer Power Pilot OS."

channel=$(jq -r '.channel // "stable"' "${DATA}/updater.json")
if [ "$channel" = stable ]; then
    ok "stable update channel"
else
    problem "the update channel is '${channel}'. Leave the beta program and wait for a stable version."
fi

if [ "$(jq -r '.override_image // false' "${DATA}/homeassistant.json")" = false ]; then
    ok "standard Core image"
else
    problem "a Core image was chosen by hand: $(jq -r .image "${DATA}/homeassistant.json"). It would stay in place. Undo it first: ha core options --image ghcr.io/home-assistant/${SUPERVISOR_MACHINE}-homeassistant"
fi

core=$(jq -r '.version // ""' "${DATA}/homeassistant.json")
case "$core" in
    "" | landingpage) problem "Home Assistant is not installed yet, finish the installation first"; core="" ;;
esac

# is_withdrawn core|os VERSION: did we take it back? The version file no longer
# names it, but this script installs the versions it was told, not the newest.
is_withdrawn() {
    printf '%s' "$withdrawn" | jq -e --arg part "$1" --arg v "$2" 'any(.[$part][]; . == $v)' > /dev/null
}

core_image="" supervisor_ref="" withdrawn=""
if versions=$(curl -fsSL --retry 3 --retry-all-errors --max-time 30 "${VERSION_URL}"); then
    field() { printf '%s' "$versions" | jq -r --arg m "${SUPERVISOR_MACHINE}" --arg b "${VARIANT_ID}" "$1 // \"\"" 2> /dev/null || true; }

    # A file without this machine is refused as a whole: no update ever again
    [ "$(field .channel)" = stable ] || problem "the Power Pilot version file is damaged or not for the stable channel"
    latest=$(field '.homeassistant[$m]')
    offered=$(field '.hassos[$b]')
    if [ -n "$latest" ] && [ -n "$offered" ]; then
        ok "Power Pilot supports ${VARIANT_ID} (${SUPERVISOR_MACHINE})"
    else
        problem "Power Pilot does not support ${VARIANT_ID} (${SUPERVISOR_MACHINE}) yet"
    fi

    withdrawn=$(curl -fsSL --retry 3 --retry-all-errors --max-time 30 "${VERSION_URL%/*}/power-pilot.json" \
        | jq -ce '.withdrawn | select(all(.core, .os; type == "array"))' 2> /dev/null) \
        || problem "the list of withdrawn versions can't be read. Try again later."
    if is_withdrawn os "${NEW_VERSION}"; then
        problem "Power Pilot OS ${NEW_VERSION} was withdrawn because of a problem. Use pp-migrate.sh of release ${offered:-a later version}."
    elif [ -n "$offered" ] && [ "$offered" != "${NEW_VERSION}" ]; then
        # It can be on the releases page while only beta devices get it
        problem "this is pp-migrate.sh of Power Pilot OS ${NEW_VERSION}, but Power Pilot offers ${offered} now. Use pp-migrate.sh of release ${offered}."
    fi

    core_image=$(field .images.core | sed "s/{machine}/${SUPERVISOR_MACHINE}/")
    if [ -n "$core" ] && [ -n "$latest" ]; then
        if ! vercmp "$latest" ge "$core"; then
            problem "Core ${core} is newer than Power Pilot Core ${latest}. Wait for a newer Power Pilot Core, never go back."
        elif is_withdrawn core "$core"; then
            problem "Power Pilot Core ${core} was withdrawn because of a problem. Update Home Assistant to a newer version first, or wait for one."
        elif published "${core_image}:${core}"; then
            ok "Core ${core} exists as Power Pilot Core"
        else
            problem "Power Pilot Core ${core} is not published. Update Home Assistant to ${latest} first."
        fi
    fi

    supervisor=$(field .supervisor)
    supervisor_ref="$(field .images.supervisor | sed "s/{arch}/${SUPERVISOR_ARCH}/"):${supervisor}"
    if ! vercmp "$supervisor" ge "${MIN_SUPERVISOR}"; then
        problem "the Power Pilot version file names Supervisor '${supervisor}', ${MIN_SUPERVISOR} or newer is needed"
    elif published "${supervisor_ref}"; then
        ok "Supervisor ${supervisor}"
    else
        problem "Supervisor ${supervisor_ref} can't be downloaded"
    fi
else
    problem "no answer from ${VERSION_URL}. Is there an internet connection?"
fi

free=$(($(df -Pk "${ROOT}/mnt/data" | awk 'NR == 2 {print $4}') / 1024))
if [ "$free" -ge "${MIN_FREE_MB}" ]; then
    ok "${free} MB free"
else
    problem "${free} MB free, ${MIN_FREE_MB} MB needed. Remove old backups or apps you don't use."
fi

# shellcheck disable=SC2012
backup=$(ls -t "${DATA}/backup/"*.tar 2> /dev/null | head -n 1) || true
if [ -n "$backup" ]; then
    ok "newest backup on this device: $(date -r "$backup" '+%Y-%m-%d %H:%M')"
else
    echo "  NOTE  there is no backup on this device"
fi

[ "$problems" = 0 ] || die "${problems} problem(s), nothing was changed"
if "$check_only"; then
    echo "This device is ready. Nothing was changed."
    exit 0
fi

# ---- Ask ---------------------------------------------------------------------
if "$ask"; then
    cat << EOF

BEFORE YOU GO ON
  1. Make a full backup, with history and apps (Settings > System > Backups).
  2. Download it to another device. A backup on this device does not help when
     its disk fails.
  3. Save the encryption key of the backups there too (the emergency kit).

EOF
    printf 'Is the backup on another device, with its key? Type yes: '
    read -r answer || answer=""
    [ "$answer" = yes ] || die "nothing was changed"
fi

# ---- Download, while Home Assistant keeps running ----------------------------
rm -rf "${WORK}"
mkdir -p "${WORK}"
trap 'rm -rf "${WORK}"' EXIT
bundle="haos_${VARIANT_ID}-${NEW_VERSION}.raucb"

echo "Downloading ${bundle}"
curl -fL --retry 5 --retry-all-errors -sS -o "${WORK}/ca.pem" "${RELEASE_URL}/power-pilot-os-ca.pem"
curl -fL --retry 5 --retry-all-errors -sS -o "${WORK}/${bundle}" "${RELEASE_URL}/${bundle}"

# The fingerprint openssl shows for a certificate is the hash of its DER form
[ "$(grep -c 'BEGIN CERTIFICATE' "${WORK}/ca.pem")" = 1 ] || die "the CA file must hold one certificate, nothing was changed"
actual=$(sed -n '/BEGIN CERTIFICATE/,/END CERTIFICATE/{/-----/d;p;}' "${WORK}/ca.pem" | base64 -d | sha256sum | cut -d ' ' -f 1)
[ "$actual" = "${CA_SHA256}" ] || die "wrong CA certificate (${actual}), nothing was changed"

# Signed by us, for this board, and the version we asked for
rauc --keyring="${WORK}/ca.pem" info --output-format=shell "${WORK}/${bundle}" > "${WORK}/info" 2> "${WORK}/log" || {
    cat "${WORK}/log" >&2
    die "the update is not signed by Power Labs, nothing was changed. Is the clock right? It is $(date)."
}
grep -qx "RAUC_MF_COMPATIBLE='haos-${VARIANT_ID}'" "${WORK}/info" || die "the update is for another device, nothing was changed"
grep -qx "RAUC_MF_VERSION='${NEW_VERSION}'" "${WORK}/info" || die "the update has another version, nothing was changed"

# With both images here the first start needs little time and no luck
for ref in "${core_image}:${core}" "${supervisor_ref}"; do
    echo "Downloading ${ref}"
    pull "$ref" || die "${ref} can't be downloaded, nothing was changed"
    # The Supervisor believes the label, not the tag
    label=$(docker image inspect --format '{{index .Config.Labels "io.hass.version"}}' "$ref")
    [ "$label" = "${ref##*:}" ] || die "${ref} says it is version '${label}', nothing was changed"
    arch=$(docker image inspect --format '{{.Architecture}}' "$ref")
    case "${SUPERVISOR_ARCH}/${arch}" in
        amd64/amd64 | aarch64/arm64) ;;
        *) die "${ref} is made for ${arch}, nothing was changed" ;;
    esac
done

# ---- Install in the other slot -----------------------------------------------
# Trust our CA until the next restart only: /etc is read-only, so a copy goes over it
rm -rf "${KEYRING_DIR}"
cp -R "${ROOT}/etc/rauc" "${KEYRING_DIR}"
cat "${WORK}/ca.pem" >> "${KEYRING_DIR}/keyring.pem"
mount -o bind "${KEYRING_DIR}" "${ROOT}/etc/rauc"
trap 'umount "${ROOT}/etc/rauc"; rm -rf "${WORK}" "${KEYRING_DIR}"' EXIT

echo "Installing Power Pilot OS ${NEW_VERSION} next to Home Assistant OS ${VERSION_ID}"
rauc install "${WORK}/${bundle}" || die "the installation failed. This device still starts Home Assistant OS ${VERSION_ID}."

cat << EOF

Power Pilot OS ${NEW_VERSION} is installed. Restart now with:

    ha host reboot

Use this command, not the power button: a Raspberry Pi 5 tries the new system
only after a normal restart. The first start takes some minutes longer.
Way back: ha os boot-slot other
EOF
