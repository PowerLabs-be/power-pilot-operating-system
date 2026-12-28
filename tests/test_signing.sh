#!/bin/bash
# Do what the last job of a release does, with small made-up bundles: replace the
# throwaway signature, and look inside like a device does. Also with a new root.
# Needs rauc, erofs-utils and squashfs-tools; tests/run.sh runs it in a container.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export PP_ROOT_PASSPHRASE="only for this test"
cd "$t"

n=0
fail() { echo "not ok - $1"; cat "$t/log"; exit 1; }
# works NAME COMMAND..., refused NAME TEXT COMMAND...: it must fail and say TEXT
works() { local name="$1"; shift; "$@" > "$t/log" 2>&1 || fail "$name"; n=$((n + 1)); echo "ok $n - $name"; }
refused() {
    local name="$1" text="$2"
    shift 2
    if "$@" > "$t/log" 2>&1 || ! grep -qF -- "$text" "$t/log"; then fail "$name"; fi
    n=$((n + 1))
    echo "ok $n - $name"
}

# What the build makes: a system that trusts KEYRING, signed with a throwaway key
bundle() { # <keyring> <bundle>
    rm -rf system update "$2"
    mkdir -p system/etc/rauc system/usr/lib system/etc/systemd/system/multi-user.target.wants update
    cp "$1" system/etc/rauc/keyring.pem
    ln -s /usr/lib/systemd/system/power-pilot-adopt.service system/etc/systemd/system/multi-user.target.wants/
    cat > system/usr/lib/os-release << 'EOF'
NAME="Power Pilot OS"
ID=haos
VERSION_ID=19.0
PRETTY_NAME="Power Pilot OS 19.0"
CPE_NAME=cpe:2.3:o:home-assistant:haos:19.0:*:production:*:*:*:ova:*
VARIANT_ID=ova
SUPERVISOR_VERSION_URL=https://example.invalid/{channel}.json
EOF
    head -c 100000 /dev/urandom > system/usr/lib/data # RAUC refuses a tiny bundle
    mkfs.erofs update/rootfs.img system
    printf '[update]\ncompatible=haos-ova\nversion=19.0\n[bundle]\nformat=verity\n[image.rootfs]\nfilename=rootfs.img\n' > update/manifest.raucm
    rauc bundle --cert=build/cert.pem --key=build/key.pem update "$2"
}
sign() { "$repo/scripts/sign-bundle.sh" "$1" build/ca.pem "$2"; }
look() { "$repo/scripts/check-bundle.sh" "$1" "$2" "$3" ova 19.0; }

pki="$repo/pki/create-pki.sh"
{ "$pki" throwaway build && "$pki" root old && "$pki" release old && "$pki" root new && "$pki" release new; } > log 2>&1 || fail "certificates"
export RELEASE_CERT RELEASE_KEY SIGNING_ROOT
RELEASE_CERT=$(ls old/release-*.pem) RELEASE_KEY=$(ls old/release-*.key)

echo "# a release"
SIGNING_ROOT=old/root.pem
works "build" bundle old/root.pem built.raucb
works "sign" sign built.raucb signed.raucb
works "a device accepts it" look signed.raucb old/root.pem old/root.pem
refused "not without our signature" "not signed by" look built.raucb old/root.pem old/root.pem

echo "# the root key is lost: an update with the old signature brings the new root"
works "build" bundle new/root.pem built.raucb
works "the old certificate can sign it" "$pki" check "$RELEASE_CERT" "$RELEASE_KEY" "$SIGNING_ROOT"
works "sign" sign built.raucb change.raucb
works "a device accepts it, and then trusts the new root" look change.raucb old/root.pem new/root.pem
refused "a device that trusts only the new root does not" "not signed by" look change.raucb new/root.pem new/root.pem

echo "# the next release"
works "build" bundle new/root.pem built.raucb
refused "not with the old certificate" "not issued by" "$pki" check "$RELEASE_CERT" "$RELEASE_KEY" new/root.pem
RELEASE_CERT=$(ls new/release-*.pem) RELEASE_KEY=$(ls new/release-*.key) SIGNING_ROOT=new/root.pem
works "sign" sign built.raucb next.raucb
works "a device that has the new root accepts it" look next.raucb new/root.pem new/root.pem
refused "a device that missed the change does not" "not signed by" look next.raucb old/root.pem new/root.pem
echo "1..$n"
