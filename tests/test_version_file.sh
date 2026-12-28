#!/bin/sh
# Unit tests of scripts/check-version-file.sh.
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

# A registry with every image of the version file, for both processors
published() {
    device
    for arch in amd64 aarch64; do
        for image in "home-assistant/$arch-hassio-supervisor 2026.12.5.dev1601" "powerlabs-be/$arch-power-pilot-supervisor 2026.12.5.1" \
            "home-assistant/$arch-hassio-dns 2026.10.0" "home-assistant/$arch-hassio-audio 2026.10.0" "home-assistant/$arch-hassio-observer 2026.08.0"; do
            echo "ghcr.io/$image x $arch"
        done
    done > "$STUB/registry"
    for machine in qemux86-64 qemuarm-64; do
        for tag in landingpage 2026.12.3; do echo "ghcr.io/powerlabs-be/$machine-power-pilot-core $tag x x"; done
    done >> "$STUB/registry"
    version_file '.homeassistant["qemuarm-64"] = "2026.12.3"'
}
version_file() { edit "$STUB/www/stable.json" "$1"; }
run() { rc=0; bash "$REPO/scripts/check-version-file.sh" ova generic-aarch64 > "$OUT" 2>&1 || rc=$?; }
# stops NAME TEXT
stops() { run; check "$1" eval "[ $rc != 0 ] && said '$2'"; }

published; run
check "the official Supervisor" [ "$rc" = 0 ]
published; our_supervisor; run
check "our own Supervisor" eval '[ $rc = 0 ] && called "$OUR_SUP:2026.12.5.1" && called "ghcr.io/powerlabs-be/aarch64-power-pilot-supervisor:2026.12.5.1"'
published; our_supervisor; grep -v aarch64-power-pilot "$STUB/registry" > "$TMP/r"; mv "$TMP/r" "$STUB/registry"
stops "our own Supervisor, one processor not published" "aarch64-power-pilot-supervisor:2026.12.5.1 can"
published; version_file '.images.supervisor = "ghcr.io/someone/{arch}-supervisor"'; stops "Supervisor of someone else" "official one or ours"
published; version_file '.supervisor = "2026.12.4"'; stops "Supervisor that ignores our version file" "is older than"
published; version_file 'del(.homeassistant["qemuarm-64"])'; stops "no Core for a machine" "no Core version for qemuarm-64"
published; version_file '.channel = "beta"'; stops "wrong channel" "stable channel"
published; rm "$STUB/www/stable.json"; stops "no file" "downloaded"
published; edit "$STUB/www/power-pilot.json" 'del(.withdrawn.core)'; stops "no list of withdrawn versions" "no list of withdrawn"

finish
