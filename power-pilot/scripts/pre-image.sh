#!/bin/bash
# Runs after the root filesystem image is made and before upstream's
# post-image.sh, which signs the update bundle and checks that signature
# against this keyring. Every build signs with a throwaway key (the real key
# never gets near the build, see scripts/sign-bundle.sh), so its throwaway CA is
# added here. It is too late to end up in the image: post-build.sh made sure
# that one trusts our own CA only, and scripts/check-bundle.sh looks again.
set -euo pipefail

cat /signing/ca.pem >> "${TARGET_DIR}/etc/rauc/keyring.pem"
