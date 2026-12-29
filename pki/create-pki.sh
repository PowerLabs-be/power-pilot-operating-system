#!/bin/bash
# Make and check the certificates that sign Power Pilot OS updates.
# Read README.md in this directory first. Works with the openssl of macOS and Linux.
#
#   create-pki.sh root <dir>        once: the root CA, stays offline
#   create-pki.sh release <dir>     every 18 months: a signing certificate
#   create-pki.sh check <cert> <key> <keyring> [days]
#                                   do they belong together, and long enough?
#   create-pki.sh throwaway <dir>   a CA and certificate for one test build
set -euo pipefail
umask 077

ROOT_DAYS=7305     # 20 years
RELEASE_DAYS=1461  # 4 years
MIN_DAYS=760       # upstream's limit: an update must stay installable for 2 years
REPO=PowerLabs-be/power-pilot-operating-system

tmp=$(mktemp -d)
trap 'rm -rf "${tmp}"' EXIT

fail() { echo "ERROR: $*" >&2; exit 1; }
usage() { sed -n '2,/^set/{/^set/d;s/^# \{0,1\}//p;}' "$0"; exit 1; }
fingerprint() { openssl x509 -in "$1" -noout -fingerprint -sha256 | cut -d= -f2 | tr -d : | tr 'A-F' 'a-f'; }
enddate() { openssl x509 -in "$1" -noout -enddate | cut -d= -f2; }

# config NAME: openssl settings for a certificate with that name. The name goes in
# the file because the openssl of macOS ignores "-subj" next to "prompt = no".
# No extendedKeyUsage in the signing certificate: RAUC checks with OpenSSL's
# default purpose, which refuses a certificate marked for code signing only.
config() {
    cat > "${tmp}/openssl.cnf" << EOF
[req]
distinguished_name = dn
prompt = no
[dn]
O = Power Labs
CN = $1
[root]
basicConstraints = critical,CA:TRUE,pathlen:0
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
[release]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid
EOF
}

# self_sign KEY CERT NAME DAYS
self_sign() {
    config "$3"
    openssl req -new -x509 -sha256 -days "$4" -config "${tmp}/openssl.cnf" -extensions root \
        -key "$1" ${passin[@]+"${passin[@]}"} -out "$2"
}

# make_signer KEY CERT NAME ROOT_KEY ROOT_CERT DAYS
make_signer() {
    config "$3"
    openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -out "$1" 2> /dev/null
    openssl req -new -sha256 -config "${tmp}/openssl.cnf" -key "$1" -out "${tmp}/csr"
    openssl x509 -req -sha256 -days "$6" -in "${tmp}/csr" -CA "$5" -CAkey "$4" ${passin[@]+"${passin[@]}"} \
        -set_serial "0x$(openssl rand -hex 16)" -extfile "${tmp}/openssl.cnf" -extensions release -out "$2"
}

# check CERT KEY KEYRING [DAYS]: everything a device will look at, and a test signature
check() {
    local cert="$1" key="$2" keyring="$3" days="${4:-${MIN_DAYS}}"
    openssl x509 -in "${cert}" -noout 2> /dev/null || fail "${cert} is not a certificate (it starts with -----BEGIN CERTIFICATE-----)"
    openssl pkey -in "${key}" -noout 2> /dev/null || fail "${key} is not a private key without passphrase"
    [ "$(grep -c 'BEGIN CERTIFICATE' "${keyring}")" = 1 ] || fail "${keyring} must hold exactly one certificate, our root"
    [ "$(openssl x509 -in "${cert}" -noout -subject_hash)" != "$(openssl x509 -in "${cert}" -noout -issuer_hash)" ] \
        || fail "${cert} signed itself. Use a certificate made with: create-pki.sh release"
    [ "$(openssl pkey -in "${key}" -pubout 2> /dev/null)" = "$(openssl x509 -in "${cert}" -noout -pubkey)" ] \
        || fail "the private key does not belong to the certificate"
    openssl verify -CAfile "${keyring}" "${cert}" > "${tmp}/log" 2>&1 \
        || { cat "${tmp}/log" >&2; fail "the certificate was not issued by the root in ${keyring}"; }
    openssl x509 -in "${cert}" -noout -checkend $((days * 86400)) > /dev/null \
        || fail "the signing certificate ends on $(enddate "${cert}"), within ${days} days. Make a new one: create-pki.sh release"
    openssl x509 -in "${keyring}" -noout -checkend $((days * 86400)) > /dev/null \
        || fail "the root certificate ends on $(enddate "${keyring}"), within ${days} days"

    # The same kind of signature as in an update bundle
    echo "Power Pilot OS test" > "${tmp}/data"
    openssl cms -sign -binary -nodetach -nosmimecap -md sha256 -in "${tmp}/data" \
        -signer "${cert}" -inkey "${key}" -outform DER -out "${tmp}/cms"
    openssl cms -verify -binary -inform DER -in "${tmp}/cms" -CAfile "${keyring}" -out "${tmp}/out" 2> "${tmp}/log" \
        || { cat "${tmp}/log" >&2; fail "a test signature was refused"; }
    cmp -s "${tmp}/data" "${tmp}/out" || fail "a test signature came back damaged"

    echo "The certificate is valid until $(enddate "${cert}"), the root until $(enddate "${keyring}"). Test signature accepted."
}

outside_git() {
    mkdir -p "$1"
    if git -C "$1" rev-parse --is-inside-work-tree > /dev/null 2>&1; then
        fail "$1 is inside a git repository. Private keys must never be there, choose another directory."
    fi
}

# The tests give the passphrase in this variable, people type it
passout=() passin=()
if [ -n "${PP_ROOT_PASSPHRASE:-}" ]; then
    export PP_ROOT_PASSPHRASE
    passout=(-pass env:PP_ROOT_PASSPHRASE) passin=(-passin env:PP_ROOT_PASSPHRASE)
fi

[ $# -ge 2 ] || usage
command="$1" dir="$2"
case "${command}" in
    root)
        outside_git "${dir}"
        [ ! -e "${dir}/root.key" ] || fail "${dir}/root.key exists already. Replacing it would lock out every device."
        echo "Choose a passphrase for the root key: long, new, and stored in your password manager."
        echo "openssl asks for it twice, and once more to make the certificate."
        openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -aes-256-cbc \
            ${passout[@]+"${passout[@]}"} -out "${tmp}/root.key"
        self_sign "${tmp}/root.key" "${tmp}/root.pem" "Power Pilot OS Root CA" "${ROOT_DAYS}"
        mv "${tmp}/root.key" "${tmp}/root.pem" "${dir}/"
        cat << EOF

Made: ${dir}/root.key  SECRET, stays offline
      ${dir}/root.pem  public, goes into the repository as power-pilot/pki/keyring.pem

Fingerprint (SHA-256) of the root, publish it on your website too:
  $(fingerprint "${dir}/root.pem")

Next: create-pki.sh release ${dir}
EOF
        ;;
    release)
        outside_git "${dir}"
        [ -f "${dir}/root.key" ] && [ -f "${dir}/root.pem" ] || fail "no root.key and root.pem in ${dir}"
        name="release-$(date +%Y-%m-%d)"
        [ ! -e "${dir}/${name}.key" ] || fail "${dir}/${name}.key exists already"
        echo "openssl now asks for the passphrase of the root key."
        # Finished first: after a typing mistake nothing is left that stops the next try
        make_signer "${tmp}/release.key" "${tmp}/release.pem" "Power Pilot OS ${name}" \
            "${dir}/root.key" "${dir}/root.pem" "${RELEASE_DAYS}"
        check "${tmp}/release.pem" "${tmp}/release.key" "${dir}/root.pem"
        mv "${tmp}/release.key" "${dir}/${name}.key"
        mv "${tmp}/release.pem" "${dir}/${name}.pem"
        cat << EOF

Made: ${dir}/${name}.key  SECRET, only for GitHub
      ${dir}/${name}.pem  its certificate

Next, put both in the environment "release" on GitHub:
  gh secret set RAUC_CERTIFICATE --env release --repo ${REPO} < "${dir}/${name}.pem"
  gh secret set RAUC_PRIVATE_KEY --env release --repo ${REPO} < "${dir}/${name}.key"
Then delete ${name}.key from this computer. If it gets lost, make a new one.
EOF
        ;;
    throwaway)
        mkdir -p "${dir}"
        openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -out "${tmp}/ca.key" 2> /dev/null
        passin=()
        self_sign "${tmp}/ca.key" "${dir}/ca.pem" "Power Pilot OS throwaway TEST CA" 30
        make_signer "${dir}/key.pem" "${dir}/cert.pem" "Power Pilot OS throwaway TEST" "${tmp}/ca.key" "${dir}/ca.pem" 30
        check "${dir}/cert.pem" "${dir}/key.pem" "${dir}/ca.pem" 1
        chmod 644 "${dir}/ca.pem" "${dir}/cert.pem"
        ;;
    check)
        [ $# -ge 4 ] || usage
        shift
        check "$@"
        ;;
    *) usage ;;
esac
