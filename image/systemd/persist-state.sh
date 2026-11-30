#!/bin/sh
# Copy swtpm's permanent state from /run to disk atomically, only when it
# changed. Volatile state (PCRs, sessions) is not kept: every boot is a TPM
# reset, as on hardware.
set -eu
src=/run/shirudo-swtpm/tpm2-00.permall
dst_dir=/var/lib/shirudo-swtpm
dst="${dst_dir}/tpm2-00.permall"
install -d -m 0700 "$dst_dir"
if [ -f "$dst" ] && cmp -s "$src" "$dst"; then
    exit 0
fi
tmp="$(mktemp "${dst_dir}/.permall.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
cp "$src" "$tmp"
chmod 0600 "$tmp"
sync "$tmp"
mv "$tmp" "$dst"
trap - EXIT
