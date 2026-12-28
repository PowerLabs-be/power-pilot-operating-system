#!/bin/sh
# Unit tests of power-pilot-adopt against sample Supervisor files.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
ADOPT="$REPO/power-pilot/rootfs-overlay/usr/libexec/power-pilot-adopt"
PP_CORE="ghcr.io/powerlabs-be/{machine}-power-pilot-core"

# A Power Pilot OS that starts on the data of Home Assistant OS
pp_device() {
    device
    jq '{supervisor, image: (.images | {homeassistant: .core, supervisor, cli, dns, audio, observer, multicast})}' \
        "$HERE/data/version.json" > "$PP_ROOT/usr/lib/power-pilot/seed.json"
    built_with "$SUP" 2026.12.5.dev1601
    cp "$DATA/homeassistant.json" "$TMP/homeassistant.before"
    cp "$DATA/updater.json" "$TMP/updater.before"
}
run() { rc=0; "$TEST_SH" "$ADOPT" > "$OUT" 2>&1 || rc=$?; }
# built_with IMAGE VERSION: the Supervisor in the version file when this OS was built
built_with() {
    os_release_file "Power Pilot OS" 19.0
    printf 'SUPERVISOR_IMAGE="%s"\nSUPERVISOR_VERSION_URL="https://example.invalid/{channel}.json"\n' "$1" >> "$PP_ROOT/etc/os-release"
    edit "$PP_ROOT/usr/lib/power-pilot/seed.json" ".supervisor = \"$2\" | .image.supervisor = \"$(echo "$1" | sed 's/amd64/{arch}/')\""
}
# local_images "IMAGE TAG VERSION"...
local_images() { printf '%s amd64\n' "$@" > "$STUB/local"; }
# latest VERSION [IMAGE]
latest() { [ "$(awk -v i="${2:-$SUP}" '$1 == i && $2 == "latest" {print $3}' "$STUB/local")" = "$1" ]; }
is() { [ "$(jq -c "$1" "$DATA/updater.json")" = "$2" ]; }
core_file_same() { cmp "$TMP/homeassistant.before" "$DATA/homeassistant.json"; }
updater_same() { cmp "$TMP/updater.before" "$DATA/updater.json"; }
no_network() { never "curl" && never "docker pull"; }

echo "# first start after a migration, old Supervisor"
pp_device; run
check "succeeds" [ "$rc" = 0 ]
check "Supervisor replaced by the version from the version file" latest 2026.12.5.dev1601
check "version file fetched for the device's channel" called "https://example.invalid/stable.json"
check "Core image is ours" is .image.homeassistant "\"$PP_CORE\""
check "channel kept" is .channel '"stable"'
check "auto_update: false kept" is .auto_update false
check "all version numbers gone" is 'keys' '["auto_update","channel","image"]'
check "seven image names" is '.image | length' 7
check "original kept as a copy" cmp "$TMP/updater.before" "$DATA/updater.json.haos"
check "homeassistant.json not touched" core_file_same

echo "# every later start"
cp "$DATA/updater.json" "$TMP/updater.before"; : > "$STUB/log"; rm "$STUB/www/stable.json"; run
check "succeeds" [ "$rc" = 0 ]
check "no network" no_network
check "nothing written" updater_same
edit "$DATA/updater.json" '. + {homeassistant: "2027.1.0", supervisor: "2027.01.0"}'
cp "$DATA/updater.json" "$TMP/updater.before"; run
check "a file filled in by the Supervisor stays" updater_same
edit "$DATA/updater.json" '.image.homeassistant = "ghcr.io/powerlabs-be/{machine}-renamed"'
cp "$DATA/updater.json" "$TMP/updater.before"; run
check "a newer image name of ours stays" updater_same

echo "# Supervisor downloaded by pp-migrate.sh"
pp_device; echo "$SUP 2026.12.5.dev1601 2026.12.5.dev1601 amd64" >> "$STUB/local"; rm "$STUB/www/stable.json"; run
check "succeeds offline" [ "$rc" = 0 ]
check "used" latest 2026.12.5.dev1601
check "no network" no_network
check "Core image is ours" is .image.homeassistant "\"$PP_CORE\""

echo "# Supervisor that is new enough"
for version in 2026.12.5.dev1601 2026.12.5.dev2805 2026.12.5 2027.01.0; do
    pp_device; echo "$SUP latest $version amd64" > "$STUB/local"; run
    check "$version stays, no network" eval "latest $version && no_network"
    check "$version: Core image is ours" is .image.homeassistant "\"$PP_CORE\""
done

echo "# Supervisor that is too old"
for version in 2026.12.4 2026.12.4.dev1412 2026.12.5.dev1502 2026.09.0 2025.12.3; do
    pp_device; echo "$SUP latest $version amd64" > "$STUB/local"; run
    check "$version is replaced" latest 2026.12.5.dev1601
done

echo "# version number nobody can read"
pp_device; echo "$SUP latest 99.9.9dev amd64" > "$STUB/local"; run
check "left alone" eval 'latest 99.9.9dev && no_network'

echo "# the version file names our own Supervisor"
OURS='"ghcr.io/powerlabs-be/{arch}-power-pilot-supervisor"'
pp_device; our_supervisor; built_with "$OUR_SUP" 2026.12.5.1
local_images "$SUP latest 2026.12.4" "$OUR_SUP 2026.12.5.1 2026.12.5.1"; run
check "after pp-migrate.sh: ours starts, no network" eval '[ $rc = 0 ] && latest 2026.12.5.1 "$OUR_SUP" && no_network'
check "Home Assistant OS in the other slot would start the same one" latest 2026.12.5.1
check "updater.json names it" is .image.supervisor "$OURS"
: > "$STUB/log"; run
check "every later start: nothing to do" eval '[ ! -s "$OUT" ] && never "docker tag" && no_network'
pp_device; our_supervisor; built_with "$OUR_SUP" 2026.12.5.1; run
check "not downloaded yet: haos-supervisor does it, file is ready" eval '[ $rc = 0 ] && no_network && is .image.supervisor "$OURS"'
pp_device; our_supervisor; run
check "OS from before that: downloads ours" eval '[ $rc = 0 ] && called "pull --quiet $OUR_SUP:2026.12.5.1" && latest 2026.12.5.1'
pp_device; rm "$STUB/www/stable.json"; built_with "$OUR_SUP" 2026.12.5.1; local_images "$SUP latest 2026.12.5.1"; run
check "OS update, same Supervisor under the official name: no network" eval '[ $rc = 0 ] && latest 2026.12.5.1 "$OUR_SUP" && no_network'
pp_device; built_with "$OUR_SUP" 2026.12.5.1; local_images "$SUP latest 2027.01.0" "$OUR_SUP 2026.12.5.1 2026.12.5.1"; run
check "never an older one than the device has" eval 'latest 2027.01.0 "$OUR_SUP" && latest 2027.01.0'
pp_device; built_with "$OUR_SUP" 2026.12.5.dev160101
local_images "$OUR_SUP latest 2026.12.5.dev1601" "$OUR_SUP 2026.12.5.dev160101 2026.12.5.dev160101"; run
check "ours on a development version" latest 2026.12.5.dev160101 "$OUR_SUP"

echo "# and the official one again"
pp_device; built_with "$SUP" 2027.01.0; local_images "$OUR_SUP latest 2027.01.0"; run
check "OS update, same Supervisor under our name: no network" eval '[ $rc = 0 ] && latest 2027.01.0 && no_network'
pp_device; built_with "$SUP" 2027.01.0; local_images "$SUP latest 2026.12.5.dev1601" "$OUR_SUP latest 2026.12.5.1"; run
check "an old one from the time before is not started" latest 2026.12.5.1
pp_device; built_with "$SUP" 2027.01.0; local_images "$SUP latest 2026.12.4"
edit "$STUB/www/stable.json" '.supervisor = "2027.01.0"'; echo "$SUP 2027.01.0 2027.01.0 amd64" >> "$STUB/registry"; run
check "downloads the official one" eval 'called "pull --quiet $SUP:2027.01.0" && latest 2027.01.0'

echo "# old Supervisor, no network"
pp_device; rm "$STUB/www/stable.json"; : > "$STUB/registry"; run
check "fails, so systemd shows it" [ "$rc" = 1 ]
check "Supervisor stays" latest 2026.12.4
check "updater.json untouched" updater_same

echo "# version file not reachable, registry is"
pp_device; rm "$STUB/www/stable.json"; run
check "takes the version this OS was built with" latest 2026.12.5.dev1601

echo "# version file without a name for the Supervisor image"
pp_device; edit "$STUB/www/stable.json" 'del(.images.supervisor)'; run
check "takes the version this OS was built with" latest 2026.12.5.dev1601

echo "# version file names an old Supervisor"
pp_device; edit "$STUB/www/stable.json" '.supervisor = "2026.12.4"'; run
check "takes the version this OS was built with" latest 2026.12.5.dev1601

echo "# Docker does not answer"
pp_device; touch "$STUB/docker-down"; run
check "fails" [ "$rc" = 1 ]
check "updater.json untouched" updater_same

echo "# Core image chosen by the user"
pp_device
edit "$DATA/homeassistant.json" '.override_image = true | .image = "ghcr.io/someone/core"'
cp "$DATA/homeassistant.json" "$TMP/homeassistant.before"; run
check "homeassistant.json not touched" core_file_same
check "said so" said "override_image"

echo "# other states"
pp_device; edit "$DATA/updater.json" '.channel = "beta"'; cp "$STUB/www/stable.json" "$STUB/www/beta.json"; run
check "beta: own version file, channel kept" eval 'called "/beta.json" && is .channel "\"beta\""'
pp_device; rm "$DATA/updater.json"; run
check "no updater.json: Supervisor still replaced, no file made" eval '[ $rc = 0 ] && latest 2026.12.5.dev1601 && [ ! -e "$DATA/updater.json" ]'
pp_device; echo '{"channel": "sta' > "$DATA/updater.json"; cp "$DATA/updater.json" "$TMP/updater.before"; run
check "damaged updater.json is left to the Supervisor" eval '[ $rc = 0 ] && updater_same'
pp_device; : > "$STUB/local"; run
check "no Supervisor image: haos-supervisor downloads it, file is ready" eval '[ $rc = 0 ] && no_network && is .image.homeassistant "\"$PP_CORE\""'
pp_device; run; cp "$TMP/updater.before" "$DATA/updater.json"; run
check "back to Home Assistant OS and here again: adopted again" is .image.homeassistant "\"$PP_CORE\""

finish
