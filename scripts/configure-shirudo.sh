#!/usr/bin/env bash
# Turn the Ubuntu builder, now running the shirudo kernel, into a shirudo
# target: the shirudo target package with the operator's certificate, its
# dm-verity runtime and config images, and a software TPM started from the
# initrd (Hetzner Cloud has no vTPM). Runs as root on the Packer builder.
#
# Environment: ASSETS_BASE_URL  https://github.com/<repo>/releases/download/<tag>
#              IMAGE_DIR        uploaded copy of image/
#              EXTRA_PACKAGES   space-separated, optional
set -euo pipefail

: "${ASSETS_BASE_URL:?}"
: "${IMAGE_DIR:?}"
[[ -f "${IMAGE_DIR}/dracut/91shirudo-swtpm/module-setup.sh" ]] \
    || { echo "uploaded image files missing under ${IMAGE_DIR}" >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt_get=(apt-get -o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

kernel_release="$(cat /etc/shirudo-kernel-release)"
[[ "$(uname -r)" == "$kernel_release" ]] \
    || { echo "running $(uname -r), expected ${kernel_release}" >&2; exit 1; }
for parameter in bpf.keyring_unsealed=1 dm_verity.keyring_unsealed=1 dummy.numdummies=0; do
    grep -qw "$parameter" /proc/cmdline || { echo "kernel command line lacks ${parameter}" >&2; exit 1; }
done
grep -qw bpf /sys/kernel/security/lsm

# --- Distribution kernels, now that ours is running --------------------------
mapfile -t distro_kernels < <(dpkg-query -W -f '${Package}\n' 'linux-image-*' 'linux-modules-*' \
    'linux-headers-*' 'linux-generic*' 'linux-virtual*' 'linux-kvm*' 2>/dev/null \
    | grep -v -- "${kernel_release}" || true)
if [[ "${#distro_kernels[@]}" -gt 0 ]]; then
    "${apt_get[@]}" purge -y "${distro_kernels[@]}"
fi

# --- Packages ----------------------------------------------------------------
"${apt_get[@]}" update
# shellcheck disable=SC2086
"${apt_get[@]}" install -y --no-install-recommends ca-certificates curl swtpm tpm2-tools \
    ${EXTRA_PACKAGES:-}
"${apt_get[@]}" install -y --no-install-recommends 'libtss2-tcti-device0t64' \
    || "${apt_get[@]}" install -y --no-install-recommends 'libtss2-tcti-device0'
# snapd needs AppArmor, which this kernel does not carry (its only LSM is
# bpf); unattended upgrades must not replace the held kernel; the kernel has
# no dm-multipath, so multipathd only fails.
"${apt_get[@]}" purge -y snapd unattended-upgrades apparmor multipath-tools 2>/dev/null || true

# --- shirudo target ----------------------------------------------------------
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
curl -fsSL --retry 5 -o "$work/SHA256SUMS" "${ASSETS_BASE_URL}/SHA256SUMS"
for file in shirudo-image-assets.tar.gz shirudo-target_amd64.deb bpf-cert.der; do
    curl -fsSL --retry 5 -o "$work/$file" "${ASSETS_BASE_URL}/$file"
done
(cd "$work" && sha256sum -c --quiet SHA256SUMS)

"${apt_get[@]}" install -y --no-install-recommends "$work/shirudo-target_amd64.deb"
install -d -o root -g root -m 0755 /var/lib/shirudo/keys
install -o root -g root -m 0644 "$work/bpf-cert.der" /var/lib/shirudo/keys/cert.der

assets="$work/assets"
mkdir -p "$assets"
tar -xzf "$work/shirudo-image-assets.tar.gz" -C "$assets"
runtime_root_hash="$(cat "$assets/runtime.roothash")"
grep -Fxq "runtime.root_hash = ${runtime_root_hash}" "$assets/initrd-bootstrap.conf"
grep -Fxq 'runtime.image = /var/lib/shirudo/images/runtime' "$assets/initrd-bootstrap.conf"
chown root:root "$assets/initrd-bootstrap.conf"
chmod 0644 "$assets/initrd-bootstrap.conf"

install -d -o root -g root -m 0755 /var/lib/shirudo/images
for prefix in initial runtime; do
    for suffix in img verity roothash p7s; do
        install -o root -g root -m 0644 "$assets/${prefix}.${suffix}" \
            "/var/lib/shirudo/images/${prefix}.${suffix}"
    done
done
install -D -o root -g root -m 0644 "$assets/runtime-service.conf" \
    /etc/systemd/system/shirudo.service.d/verity.conf

# Periodic units run the runtime image's binary, the only one with authority.
declare -A runtime_exec=(
    [shirudo-keepalive]='ExecStart=/run/shirudo/runtime/usr/bin/shirudo status --otel'
    [shirudo-map-export]='ExecStart=/run/shirudo/runtime/usr/bin/shirudo upatch map --all'
    [shirudo-bpm-tree-sync]='ExecStart=/run/shirudo/runtime/usr/bin/shirudo bpm tree sync'
    [shirudo-bpm-repo-update]=$'ExecStart=-/run/shirudo/runtime/usr/bin/shirudo bpm repo update\nExecStart=/run/shirudo/runtime/usr/bin/shirudo bpm upgrade'
)
for service in "${!runtime_exec[@]}"; do
    install -d -m 0755 "/etc/systemd/system/${service}.service.d"
    printf '[Service]\nExecStart=\n%s\n' "${runtime_exec[$service]}" \
        > "/etc/systemd/system/${service}.service.d/runtime.conf"
done
ln -sf /run/shirudo/runtime/usr/bin/shirudo /usr/local/bin/shirudo

# --- Software TPM --------------------------------------------------------------
module_dir=/usr/lib/dracut/modules.d/91shirudo-swtpm
install -d -m 0755 "$module_dir"
install -m 0755 "$IMAGE_DIR"/dracut/91shirudo-swtpm/module-setup.sh \
    "$IMAGE_DIR"/dracut/91shirudo-swtpm/shirudo-swtpm-load-state.sh "$module_dir/"
install -m 0644 "$IMAGE_DIR"/dracut/91shirudo-swtpm/shirudo-swtpm.service \
    "$IMAGE_DIR"/dracut/91shirudo-swtpm/shirudo-initrd-swtpm.conf "$module_dir/"
# Known, not enabled, on the root file system, so that systemd still knows the
# unit the initrd started after the switch root.
install -m 0644 "$IMAGE_DIR"/dracut/91shirudo-swtpm/shirudo-swtpm.service \
    /usr/lib/systemd/system/shirudo-swtpm.service
install -D -m 0755 "$IMAGE_DIR"/systemd/persist-state.sh /usr/libexec/shirudo-swtpm/persist-state
install -m 0644 "$IMAGE_DIR"/systemd/shirudo-swtpm-persist.service \
    "$IMAGE_DIR"/systemd/shirudo-swtpm-persist-periodic.service \
    "$IMAGE_DIR"/systemd/shirudo-swtpm-persist.timer /etc/systemd/system/
systemctl enable shirudo-swtpm-persist.service shirudo-swtpm-persist.timer
# Empty: each server manufactures its own TPM on first boot.
rm -rf /var/lib/shirudo-swtpm
install -d -m 0700 /var/lib/shirudo-swtpm
echo 'add_dracutmodules+=" shirudo-swtpm "' > /etc/dracut.conf.d/90-shirudo-swtpm.conf

# --- Initrd ------------------------------------------------------------------
# awk reads all input: an early exit would SIGPIPE ldconfig under pipefail.
tcti_device="$(ldconfig -p | awk '$1 == "libtss2-tcti-device.so.0" && !found { print $NF; found = 1 }')"
[[ -n "$tcti_device" && -r "$tcti_device" ]]
shirudo-gen-initrd --kver "$kernel_release" \
    --binary "$assets/shirudo-target" \
    --binary-path /usr/bin/shirudo \
    --bootstrap-conf "$assets/initrd-bootstrap.conf" \
    -- --no-hostonly --install "$tcti_device" --add shirudo-swtpm
initrd="/boot/initrd.img-${kernel_release}"
shirudo-gen-initrd --check "$initrd"
listing="$(lsinitrd "$initrd")"
for needle in libtss2-tcti-device.so.0 usr/bin/swtpm shirudo-swtpm.service \
    shirudo-initrd.service.d/swtpm.conf; do
    grep -q -- "$needle" <<<"$listing" || { echo "${needle} missing from ${initrd}" >&2; exit 1; }
done
update-grub
