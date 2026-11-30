# hetzner-shirudo-packer

Build a Hetzner Cloud snapshot of Ubuntu running [shirudo](https://shirudo.dev),
then start servers from it. Only BPF you signed loads on these servers, and
every upatch change is measured into a TPM.

> shirudo is pre-release. Hetzner Cloud has no vTPM, so these images use a
> software TPM (swtpm) started from the initrd. Enforcement works, but
> attestation is not hardware-rooted: anyone with root or the disk can forge
> it. Use this for labs and evaluation.

## Requirements

- [Packer](https://developer.hashicorp.com/packer/install) 1.16 or newer
- A Hetzner Cloud API token with read/write access
- Docker, only for `make keys`
- An x86 server type (`cx*`, `cpx*`, `ccx*`); arm (`cax*`) is not supported

## Quick start

This uses the published demo images, which trust the maintainer's signing
certificate. You get an enforcing shirudo server, but you cannot load your own
upatches on it. To do that, use your own keys (next section).

```sh
export HCLOUD_TOKEN=...
make build
```

The build takes about 5 minutes and prints the snapshot ID. Start a server from
it:

```sh
hcloud server create --name shirudo-1 --type cx23 --location fsn1 \
  --image <snapshot-id> --ssh-key <your-key>
ssh root@<ip> shirudo status
```

`Status: ok`, with every condition `OK`, means shirudo is enforcing.

## Use your own keys

1. Fork this repository and clone your fork.
2. Create the signing keys. The private keys stay in `~/.shirudo-operator`;
   back them up. Only the public certificates go into `certs/`.

   ```sh
   make keys
   git add certs && git commit -m "Add shirudo certificates" && git push
   ```

3. The push runs the **Build shirudo assets** workflow, which publishes a
   `shirudo-assets-*` release in your fork. No private key reaches CI.
4. Point the build at it:

   ```sh
   cp shirudo.pkrvars.hcl.example shirudo.pkrvars.hcl
   # set assets_repository and assets_release_tag
   make build
   ```

Sign upatches with the operator CLI, for example
`scripts/operator.sh build my.bpf.c --keys-dir /keys/bpf`. See
[Your first upatch](https://docs.shirudo.dev/start/guides/first-upatch.html).

## What the build does

1. Starts a temporary server from Hetzner's Ubuntu 26.04 image.
2. Installs the shirudo kernel (bpf-next with shirudo's patches) and reboots
   into it.
3. Installs the shirudo target package, your certificate and the signed
   runtime and config images.
4. Adds a dracut module that starts swtpm behind the kernel's vTPM proxy
   before `shirudo init`, and a timer that saves the TPM state to disk.
5. Builds the initrd, removes host keys and machine identity, and saves the
   snapshot.

Each server creates its own TPM identity on first boot.

## Troubleshooting

- **`error during placement (resource_unavailable)`:** Hetzner has no capacity
  for that type in that location. Set `location` or `server_type`.
- **`Timeout waiting for SSH`:** your network may block outbound SSH to
  Hetzner. Set `ssh_bastion_host` to a host that can reach it.

## Credits

The kernel and images build on [shirudo](https://github.com/shirudo-dev/shirudo)
(BSD-2-Clause). The kernel is built by
[hetzner-shirudo-kubernetes](https://github.com/victorlane/hetzner-shirudo-kubernetes),
which also runs these nodes in a Kubernetes cluster.
