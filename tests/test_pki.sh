#!/bin/bash
# Test pki/create-pki.sh from start to finish with the local openssl.
set -euo pipefail

pki="$(cd "$(dirname "$0")/.." && pwd)/pki/create-pki.sh"
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
export PP_ROOT_PASSPHRASE="only for this test"

n=0
ok() { n=$((n + 1)); echo "ok $n - $1"; }
die() { echo "not ok - $1"; [ ! -f "$t/log" ] || cat "$t/log"; exit 1; }
# refused TEXT NAME command...: must fail and say TEXT
refused() {
    local text="$1" name="$2"
    shift 2
    if "$@" > "$t/log" 2>&1; then die "$name (accepted)"; fi
    grep -qF -- "$text" "$t/log" || die "$name (other error)"
    ok "$name"
}
subject() { openssl x509 -in "$1" -noout -subject | sed 's/ *= */=/g'; }

openssl version
"$pki" root "$t/pki" > "$t/log" 2>&1 || die "root"
if PP_ROOT_PASSPHRASE="a typing mistake" "$pki" release "$t/pki" > "$t/log" 2>&1; then die "wrong passphrase (accepted)"; fi
[ "$(ls "$t/pki")" = "root.key
root.pem" ] || die "a wrong passphrase leaves files behind"
ok "after a wrong passphrase you can try again"
"$pki" release "$t/pki" > "$t/log" 2>&1 || die "release"
cert=$(ls "$t"/pki/release-*.pem) key=$(ls "$t"/pki/release-*.key) root="$t/pki/root.pem"
grep -q "Test signature accepted" "$t/log" || die "no test signature"
ok "root and release certificate, test signature accepted"

grep -q "ENCRYPTED" "$t/pki/root.key" || die "root key is not encrypted"
ok "the root key is encrypted"
[[ "$(subject "$root")" == *"CN=Power Pilot OS Root CA"* ]] || die "root name: $(subject "$root")"
[[ "$(subject "$cert")" == *"CN=Power Pilot OS release-"* ]] || die "release name: $(subject "$cert")"
ok "root and release certificate have their own name"

"$pki" throwaway "$t/thr" > "$t/log" 2>&1 || die "throwaway"
[ "$(cd "$t/thr" && echo *)" = "ca.pem cert.pem key.pem" ] || die "throwaway left other files"
ok "throwaway certificate, its CA key is gone"

"$pki" check "$cert" "$key" "$root" > "$t/log" 2>&1 || die "check"
ok "check accepts the release certificate"
refused "does not belong to" "key of another certificate" "$pki" check "$cert" "$t/thr/key.pem" "$root"
refused "was not issued by" "certificate of another root" "$pki" check "$t/thr/cert.pem" "$t/thr/key.pem" "$root"
refused "within 760 days" "certificate that ends too soon" "$pki" check "$t/thr/cert.pem" "$t/thr/key.pem" "$t/thr/ca.pem"
cat "$root" "$t/thr/ca.pem" > "$t/two.pem"
refused "exactly one certificate" "keyring with a second CA" "$pki" check "$cert" "$key" "$t/two.pem"
sed '/-----/d' "$cert" > "$t/bare.pem"
refused "is not a certificate" "secret without its BEGIN line" "$pki" check "$t/bare.pem" "$key" "$root"
: > "$t/empty"
refused "is not a certificate" "missing secret" "$pki" check "$t/empty" "$t/empty" "$root"
refused "exists already" "a second root in the same place" "$pki" root "$t/pki"
git init -q "$t/repo"
refused "inside a git repository" "keys in a git repository" "$pki" root "$t/repo/keys"

# The way RAUC looks at it: a bundle signature against a keyring
openssl cms -sign -binary -nodetach -nosmimecap -md sha256 -in "$0" -signer "$cert" -inkey "$key" -outform DER -out "$t/cms"
openssl cms -verify -binary -inform DER -in "$t/cms" -CAfile "$root" -out /dev/null 2> "$t/log" || die "cms against our root"
ok "openssl cms: accepted with our root"
refused "" "openssl cms: refused with another root" \
    openssl cms -verify -binary -inform DER -in "$t/cms" -CAfile "$t/thr/ca.pem" -out /dev/null
echo "1..$n"
