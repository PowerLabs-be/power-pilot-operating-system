# shellcheck shell=sh disable=SC2034
# Shared by the shell tests. Needs jq and the usual small tools, no root.
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
TEST_SH="${TEST_SH:-sh}" # shell to run the scripts with
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
export PATH="$HERE/stubs:$PATH"
SUP=ghcr.io/home-assistant/amd64-hassio-supervisor
OUR_SUP=ghcr.io/powerlabs-be/amd64-power-pilot-supervisor
n=0 failed=0

ok() { n=$((n + 1)); echo "ok $n - $1"; }
not_ok() { n=$((n + 1)); failed=$((failed + 1)); echo "not ok $n - $1"; sed 's/^/    /' "$OUT" "$STUB/log"; }
# check NAME command...
check() { name="$1"; shift; if "$@" > /dev/null 2>&1; then ok "$name"; else not_ok "$name"; fi; }
said() { grep -qF -- "$1" "$OUT"; }
called() { grep -qF -- "$1" "$STUB/log"; }
never() { ! grep -qF -- "$1" "$STUB/log"; }
finish() { echo "1..$n"; [ "$failed" = 0 ] || { echo "$failed failed"; exit 1; }; }

# A fresh device: Home Assistant OS, everything normal
device() {
    export STUB="$TMP/stub" PP_ROOT="$TMP/root"
    OUT="$TMP/out"
    DATA="$PP_ROOT/mnt/data/supervisor"
    rm -rf "$STUB" "$PP_ROOT"
    mkdir -p "$STUB/www" "$DATA/backup" "$PP_ROOT/etc/rauc" "$PP_ROOT/run" "$PP_ROOT/usr/lib/power-pilot"
    : > "$STUB/log"
    : > "$OUT"
    cp "$HERE/data/updater.haos.json" "$DATA/updater.json"
    cp "$HERE/data/homeassistant.json" "$DATA/homeassistant.json"
    cp "$HERE/data/version.json" "$STUB/www/stable.json"
    echo '{"withdrawn": {"core": ["2026.12.2"], "os": ["18.9"], "supervisor": []}}' > "$STUB/www/power-pilot.json"
    echo "$SUP latest 2026.12.4 amd64" > "$STUB/local"
    cat > "$STUB/registry" << EOF
$SUP 2026.12.4 2026.12.4 amd64
$SUP 2026.12.5.dev1601 2026.12.5.dev1601 amd64
$OUR_SUP 2026.12.5.1 2026.12.5.1 amd64
ghcr.io/powerlabs-be/qemux86-64-power-pilot-core 2026.12.3 2026.12.3 amd64
EOF
    echo 20000000 > "$STUB/free-kb"
    echo 0 > "$STUB/uid"
}
# os_release_file NAME VERSION: the same fields as on a real device
os_release_file() {
    cat > "$PP_ROOT/etc/os-release" << EOF
NAME="$1"
VERSION="$2 (Open Virtual Appliance)"
ID=haos
VERSION_ID=$2
PRETTY_NAME="$1 $2"
CPE_NAME=cpe:2.3:o:home-assistant:haos:$2:*:production:*:*:*:ova:*
HOME_URL=https://example.invalid/
VARIANT="$1 Open Virtual Appliance"
VARIANT_ID=ova
SUPERVISOR_MACHINE=qemux86-64
SUPERVISOR_ARCH=amd64
EOF
}
# edit FILE jq-program
edit() { jq "$2" "$1" > "$1.new" && mv "$1.new" "$1"; }
# The version file names the Supervisor we build ourselves
our_supervisor() {
    edit "$STUB/www/stable.json" '.supervisor = "2026.12.5.1"
        | .images.supervisor = "ghcr.io/powerlabs-be/{arch}-power-pilot-supervisor"'
}
