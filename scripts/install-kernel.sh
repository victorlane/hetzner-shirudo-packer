#!/usr/bin/env bash
# Install the shirudo kernel from a GitHub release (see kernel_repository) and
# make it the only kernel GRUB boots. Runs as root on the Packer builder.
#
# Environment: RELEASE_BASE_URL  https://github.com/<repo>/releases/download
#              KERNEL_RELEASE_TAG
set -euo pipefail

: "${RELEASE_BASE_URL:?}"
: "${KERNEL_RELEASE_TAG:?}"

export DEBIAN_FRONTEND=noninteractive
apt_get=(apt-get -o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

cloud-init status --wait >/dev/null || true

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
base="${RELEASE_BASE_URL}/${KERNEL_RELEASE_TAG}"
curl -fsSL --retry 5 -o "$work/SHA256SUMS" "$base/SHA256SUMS"
mapfile -t wanted < <(awk '$2 ~ /^(linux-image-|linux-headers-).*\.deb$|^config-|^BUILD-INFO$/ { print $2 }' "$work/SHA256SUMS")
[[ "${#wanted[@]}" -ge 3 ]] || { echo "release ${KERNEL_RELEASE_TAG} lacks kernel packages" >&2; exit 1; }
for file in "${wanted[@]}"; do
    curl -fsSL --retry 5 -o "$work/$file" "$base/$file"
done
(cd "$work" && sha256sum -c --ignore-missing --quiet SHA256SUMS)

kernel_release="$(sed -n 's/^kernelrelease=//p' "$work/BUILD-INFO")"
[[ -n "$kernel_release" ]]

"${apt_get[@]}" update
# dracut replaces initramfs-tools; shirudo-gen-initrd builds with dracut.
"${apt_get[@]}" install -y --no-install-recommends dracut

# The kernel builds the BPF LSM as its only LSM (CONFIG_LSM="bpf"). The two
# keyring parameters let shirudo-initrd.service enrol and seal the keyrings.
# The built-in dummy driver would create dummy0 at boot, which cloud-init then
# picks as the fallback NIC for its metadata DHCP instead of the real one.
cat > /etc/default/grub.d/99-shirudo.cfg <<'EOF'
GRUB_DEFAULT=0
GRUB_TIMEOUT=1
GRUB_CMDLINE_LINUX_DEFAULT="${GRUB_CMDLINE_LINUX_DEFAULT} bpf.keyring_unsealed=1 dm_verity.keyring_unsealed=1 dummy.numdummies=0"
EOF

"${apt_get[@]}" install -y --no-install-recommends "$work"/linux-image-*.deb "$work"/linux-headers-*.deb
cmp -s "$work/config-${kernel_release}" "/boot/config-${kernel_release}" \
    || { echo "installed kernel config differs from the release" >&2; exit 1; }

apt-mark hold "linux-image-${kernel_release}" "linux-headers-${kernel_release}"

update-grub
printf '%s\n' "$kernel_release" > /etc/shirudo-kernel-release
install -m 0644 "$work/BUILD-INFO" /etc/shirudo-kernel-build
