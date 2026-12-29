#!/bin/sh
# Unit tests of pp-migrate.sh: the preflight, and the order of the installation.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
MIGRATE="$REPO/migrate/pp-migrate.sh"
CORE=ghcr.io/powerlabs-be/qemux86-64-power-pilot-core

haos_device() {
    device
    os_release_file "Home Assistant OS" 18.4
    echo "home assistant keyring" > "$PP_ROOT/etc/rauc/keyring.pem"
    # Any bytes will do, the fingerprint is the hash of what is between the lines
    printf -- '-----BEGIN CERTIFICATE-----\n%s\n-----END CERTIFICATE-----\n' "$(echo "our root" | base64)" > "$STUB/www/power-pilot-os-ca.pem"
    PP_CA_SHA256=$(echo "our root" | sha256sum | cut -d ' ' -f 1)
    export PP_CA_SHA256 PP_VERSION=19.0
    echo bundle > "$STUB/www/haos_ova-19.0.raucb"
    printf "RAUC_MF_COMPATIBLE='haos-ova'\nRAUC_MF_VERSION='19.0'\n" > "$STUB/rauc-info"
    touch "$DATA/backup/abcd1234.tar"
}
os_release() { sed "s|^$1=.*|$1=$2|" "$PP_ROOT/etc/os-release" > "$TMP/o" && mv "$TMP/o" "$PP_ROOT/etc/os-release"; }
version_file() { edit "$STUB/www/stable.json" "$1"; }
our_file() { edit "$STUB/www/power-pilot.json" "$1"; }
run() { rc=0; "$TEST_SH" "$MIGRATE" "$@" > "$OUT" 2>&1 < /dev/null || rc=$?; }
answer() { rc=0; echo "$1" | "$TEST_SH" "$MIGRATE" > "$OUT" 2>&1 || rc=$?; }
untouched() { never "rauc install" && never "mount" && never "docker pull"; }
# stops NAME TEXT: the preflight refuses, says TEXT and changes nothing
stops() { run --yes; check "$1" eval "[ $rc != 0 ] && said '$2' && untouched"; }

echo "# preflight"
haos_device; run --check
check "a normal device is ready" eval '[ $rc = 0 ] && said "This device is ready"'
check "--check changes nothing" untouched
check "tells about the newest backup" said "newest backup on this device: 2"
check "asks for the Core version that is installed" called "manifest inspect $CORE:2026.12.3"

for v in 18.3 18.5 18.10 19.0 19.0.rc1; do
    haos_device; os_release VERSION_ID $v; run --check
    check "Home Assistant OS $v is accepted" [ "$rc" = 0 ]
done
for v in 18.2 18.0 17.3 9.5; do
    haos_device; os_release VERSION_ID $v; stops "Home Assistant OS $v is refused" "is too old"
done
haos_device; os_release VERSION_ID 19.1; stops "newer than ours" "Wait for a newer Power Pilot OS"
haos_device; os_release ID debian; stops "not Home Assistant OS" "not Home Assistant OS"
haos_device; os_release NAME '"Power Pilot OS"'; stops "already Power Pilot OS" "already"
haos_device; echo 1000 > "$STUB/uid"; stops "not root" "as root"
haos_device; edit "$DATA/updater.json" '.channel = "beta"'; stops "beta channel" "update channel"
haos_device; edit "$DATA/homeassistant.json" '.override_image = true | .image = "ghcr.io/someone/core"'; stops "own Core image" "ghcr.io/someone/core"
haos_device; edit "$DATA/homeassistant.json" '.version = "landingpage"'; stops "installation not finished" "not installed yet"
haos_device; grep -v powerlabs "$STUB/registry" > "$TMP/r"; mv "$TMP/r" "$STUB/registry"; stops "Core version not published" "2026.12.3 is not published"
haos_device; edit "$DATA/homeassistant.json" '.version = "2026.12.4"'; stops "Core newer than ours" "never go back"
haos_device; edit "$DATA/homeassistant.json" '.version = "2026.12.1"'; stops "Core older and not published" "Update Home Assistant to 2026.12.3 first"
haos_device; our_file '.withdrawn.core += ["2026.12.3"]'; version_file '.homeassistant["qemux86-64"] = "2026.12.3.1"'; stops "Core that was withdrawn, there is a repaired one" "Core 2026.12.3 was withdrawn"
haos_device; our_file '.withdrawn.os += ["19.0"]'; stops "Power Pilot OS that was withdrawn" "OS 19.0 was withdrawn"
haos_device; version_file '.hassos.ova = "18.9"'; stops "Power Pilot OS that is not on stable yet" "of release 18.9"
haos_device; version_file '.hassos.ova = "19.1"'; stops "script of an older release" "of release 19.1"
haos_device; our_file 'del(.withdrawn.core)'; stops "no list of withdrawn Core versions" "withdrawn versions can"
haos_device; echo "<html>" > "$STUB/www/power-pilot.json"; stops "list of withdrawn versions is no JSON" "withdrawn versions can"
haos_device; rm "$STUB/www/power-pilot.json"; stops "no list of withdrawn versions" "withdrawn versions can"
haos_device; version_file 'del(.homeassistant["qemux86-64"])'; stops "version file without this machine" "does not support ova"
haos_device; version_file 'del(.hassos.ova)'; stops "version file without this board" "does not support ova"
haos_device; version_file '.supervisor = "2026.12.4"'; stops "version file with an old Supervisor" "2026.12.5.dev1601 or newer is needed"
haos_device; version_file 'del(.supervisor)'; stops "version file without Supervisor" "2026.12.5.dev1601 or newer is needed"
haos_device; grep -v dev1601 "$STUB/registry" > "$TMP/r"; mv "$TMP/r" "$STUB/registry"; stops "Supervisor not downloadable" "download"
haos_device; our_supervisor; grep -v 2026.12.5.1 "$STUB/registry" > "$TMP/r"; mv "$TMP/r" "$STUB/registry"; stops "our own Supervisor not published" "$OUR_SUP:2026.12.5.1"
haos_device; version_file '.channel = "beta"'; stops "version file of another channel" "not for the stable channel"
haos_device; echo "<html>" > "$STUB/www/stable.json"; stops "version file is no JSON" "damaged"
haos_device; rm "$STUB/www/stable.json"; stops "no version file" "no answer from"
haos_device; echo 4000000 > "$STUB/free-kb"; stops "little space" "5000 MB needed"
haos_device; os_release VERSION_ID 18.1; echo 1 > "$STUB/free-kb"; edit "$DATA/updater.json" '.channel = "dev"'
stops "shows every problem at once" "3 problem(s)"
haos_device; unset PP_CA_SHA256; stops "script that was not taken from a release" "Download pp-migrate.sh from a release"

echo "# backup question"
haos_device; answer no
check "no: stops, nothing changed" eval '[ $rc != 0 ] && untouched'
haos_device; answer yes
check "yes: installs" eval '[ $rc = 0 ] && called "rauc install"'
check "reminds of the encryption key" said "encryption key"
haos_device; run
check "no answer possible: stops" eval '[ $rc != 0 ] && untouched'
haos_device; rm "$DATA/backup/"*; run --check
check "says that there is no backup" said "no backup on this device"

echo "# installation"
haos_device; run --yes
check "succeeds" eval '[ $rc = 0 ] && said "ha host reboot"'
check "downloads Core and Supervisor first" eval 'called "pull --quiet $CORE:2026.12.3" && called "pull --quiet $SUP:2026.12.5.dev1601"'
check "installs with both CAs trusted" eval 'grep -q "home assistant keyring" "$STUB/keyring-at-install" && grep -q "BEGIN CERT" "$STUB/keyring-at-install"'
check "the keyring of the running system is back" eval '[ "$(cat "$PP_ROOT/etc/rauc/keyring.pem")" = "home assistant keyring" ]'
check "cleans up" eval '[ ! -e "$PP_ROOT/mnt/data/power-pilot-migration" ] && [ ! -e "$PP_ROOT/run/power-pilot-rauc" ]'
check "the Supervisor in use is not replaced" eval 'grep -q "^$SUP latest 2026.12.4 " "$STUB/local"'
check "Supervisor files not changed" eval 'cmp "$HERE/data/updater.haos.json" "$DATA/updater.json" && cmp "$HERE/data/homeassistant.json" "$DATA/homeassistant.json"'
haos_device; our_supervisor; run --yes
check "our own Supervisor: downloaded, the one in use is not replaced" eval '[ $rc = 0 ] && called "pull --quiet $OUR_SUP:2026.12.5.1" && grep -q "^$SUP latest 2026.12.4 " "$STUB/local"'
haos_device; touch "$STUB/install-fails"; run --yes
check "failed installation: says so, keyring is back" eval '[ $rc != 0 ] && said "still starts Home Assistant OS 18.4" && [ "$(cat "$PP_ROOT/etc/rauc/keyring.pem")" = "home assistant keyring" ]'

haos_device; echo 2 > "$STUB/pull-fails"; run --yes
check "a download that fails twice is tried again" eval '[ $rc = 0 ] && called "rauc install"'
haos_device; echo 9 > "$STUB/pull-fails"; run --yes
check "a download that keeps failing stops it" eval '[ $rc != 0 ] && said "download" && never "rauc install" && never "mount"'

# refuses NAME TEXT: stopped after the download, before anything is installed
refuses() { run --yes; check "$1" eval "[ $rc != 0 ] && said '$2' && never 'rauc install' && never 'mount'"; }
haos_device; export PP_CA_SHA256=0000; refuses "wrong CA fingerprint" "wrong CA certificate"
haos_device; cat "$STUB/www/power-pilot-os-ca.pem" "$STUB/www/power-pilot-os-ca.pem" > "$TMP/c"; mv "$TMP/c" "$STUB/www/power-pilot-os-ca.pem"; refuses "second CA in the file" "must hold one certificate"
haos_device; rm "$STUB/rauc-info"; refuses "bundle not signed by us" "not signed by Power Labs"
haos_device; sed 's/haos-ova/haos-rpi5-64/' "$STUB/rauc-info" > "$TMP/i"; mv "$TMP/i" "$STUB/rauc-info"; refuses "bundle for another board" "another device"
haos_device; sed 's/19.0/18.9/' "$STUB/rauc-info" > "$TMP/i"; mv "$TMP/i" "$STUB/rauc-info"; refuses "bundle with another version" "another version"
haos_device; sed 's/2026.12.3 amd64/2026.12.3.1 amd64/' "$STUB/registry" > "$TMP/r"; mv "$TMP/r" "$STUB/registry"; refuses "Core label differs from its tag" "says it is version"
haos_device; sed 's/2026.12.3 amd64/2026.12.3 arm64/' "$STUB/registry" > "$TMP/r"; mv "$TMP/r" "$STUB/registry"; refuses "Core for another processor" "made for arm64"

echo "# shared with power-pilot-adopt"
ADOPT="$REPO/power-pilot/rootfs-overlay/usr/libexec/power-pilot-adopt"
part() { sed -n -e '/^vercmp() {$/,/^}$/p' "$1"; grep -o '^MIN_SUPERVISOR="[^"]*"' "$1"; }
part "$ADOPT" > "$TMP/a"; part "$MIGRATE" > "$TMP/b"
check "same version comparison and minimum" eval '[ -s "$TMP/a" ] && cmp "$TMP/a" "$TMP/b"'
# The device's jq is built without regular expressions
check "no regular expressions in jq" eval '! grep -nE "\b(test|match|capture|scan|sub|gsub|splits)\(" "$ADOPT" "$MIGRATE"'

finish
