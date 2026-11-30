#!/usr/bin/env bash
# Strip builder identity from the snapshot: every server cloned from it gets
# fresh SSH host keys, machine ID, cloud-init state and software TPM.
set -euo pipefail

apt-get clean
rm -rf /var/lib/apt/lists/*
cloud-init clean --logs --machine-id --seed
rm -f /etc/ssh/ssh_host_*
rm -f /root/.ssh/authorized_keys
rm -rf /var/lib/shirudo-swtpm/*
truncate -s 0 /etc/machine-id
rm -f /var/lib/dbus/machine-id
journalctl --rotate >/dev/null 2>&1 || true
journalctl --vacuum-time=1s >/dev/null 2>&1 || true
fstrim -av || true
sync
