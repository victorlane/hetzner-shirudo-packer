#!/bin/sh
# Copy the persisted swtpm state from the root file system into /run. On a
# node's first boot there is none, and swtpm manufactures a TPM with fresh
# seeds, so every node cloned from the snapshot gets its own TPM identity.
set -eu
mkdir -p /run/shirudo-swtpm
chmod 0700 /run/shirudo-swtpm
if [ -f /sysroot/var/lib/shirudo-swtpm/tpm2-00.permall ]; then
    cp /sysroot/var/lib/shirudo-swtpm/tpm2-00.permall /run/shirudo-swtpm/
fi
