#!/bin/bash
# dracut module "shirudo-swtpm": start a software TPM in the initrd so that
# shirudo-initrd.service finds /dev/tpmrm0 on Hetzner Cloud, which has no
# vTPM. swtpm runs behind the kernel's vTPM proxy with its state in
# /run/shirudo-swtpm, which systemd carries across the switch to the root
# file system, and keeps running there (argv[0] starts with '@').
# shirudo-swtpm-persist.service copies the state to /var/lib/shirudo-swtpm.
# shellcheck disable=SC2154

check() {
    require_binaries swtpm || return 1
    return 255
}

depends() {
    echo systemd shirudo
}

install() {
    inst_multiple swtpm cp mkdir chmod timeout sh
    inst_simple "$moddir/shirudo-swtpm.service" \
        "$systemdsystemunitdir/shirudo-swtpm.service"
    inst_simple "$moddir/shirudo-swtpm-load-state.sh" \
        /usr/libexec/shirudo-swtpm/load-state
    chmod 0755 "$initdir/usr/libexec/shirudo-swtpm/load-state"
    inst_simple "$moddir/shirudo-initrd-swtpm.conf" \
        "$systemdsystemunitdir/shirudo-initrd.service.d/swtpm.conf"
    $SYSTEMCTL -q --root "$initdir" enable shirudo-swtpm.service
}
