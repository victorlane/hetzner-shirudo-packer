/*
 * Builds a Hetzner Cloud snapshot of Ubuntu running shirudo
 * (https://shirudo.dev): a bpf-next kernel with shirudo's patches, signed-BPF
 * enforcement from the initrd, and a software TPM (Hetzner Cloud has no vTPM).
 *
 *   make init && make build
 */
packer {
  required_version = ">= 1.16.0"

  required_plugins {
    hcloud = {
      version = ">= 1.7.2"
      source  = "github.com/hetznercloud/hcloud"
    }
  }
}

variable "hcloud_token" {
  type      = string
  default   = env("HCLOUD_TOKEN")
  sensitive = true
}

variable "location" {
  type    = string
  default = "fsn1"
}

variable "server_type" {
  type        = string
  default     = "cx23"
  description = "x86 only; the kernel is not built for Hetzner CAX (arm)."
}

variable "ubuntu_image" {
  type        = string
  default     = "ubuntu-26.04"
  description = "Needs systemd 256 or newer and dracut."
}

variable "kernel_repository" {
  type        = string
  default     = "victorlane/hetzner-shirudo-kubernetes"
  description = "GitHub repository whose releases hold the shirudo kernel."
}

variable "kernel_release_tag" {
  type    = string
  default = "shirudo-kernel-7.4.0-shirudo-hetzner-20261130-x86-64-46520147651"
}

variable "assets_repository" {
  type        = string
  default     = "victorlane/hetzner-shirudo-kubernetes"
  description = "GitHub repository whose releases hold the signed shirudo images. Point it at your fork after `make keys`."
}

variable "assets_release_tag" {
  type        = string
  default     = "shirudo-assets-2e03a2726e76-46510863427"
  description = "Release from the assets workflow. The default is the demo release, which trusts the maintainer's certificate, not yours."
}

variable "packages_to_install" {
  type    = list(string)
  default = []
}

variable "ssh_bastion_host" {
  type        = string
  default     = ""
  description = "Optional jump host, for networks that block outbound SSH to Hetzner."
}

variable "ssh_bastion_username" {
  type    = string
  default = "root"
}

variable "ssh_bastion_private_key_file" {
  type    = string
  default = ""
}

locals {
  build_timestamp = formatdate("YYYYMMDD-hhmmss", timestamp())
  github_releases = "https://github.com/%s/releases/download"
}

source "hcloud" "shirudo" {
  image                   = var.ubuntu_image
  location                = var.location
  server_type             = var.server_type
  ssh_username            = "root"
  temporary_key_pair_type = "ed25519"
  ssh_timeout             = "15m"
  token                   = var.hcloud_token

  ssh_bastion_host             = var.ssh_bastion_host
  ssh_bastion_username         = var.ssh_bastion_username
  ssh_bastion_private_key_file = var.ssh_bastion_private_key_file
  ssh_bastion_agent_auth       = var.ssh_bastion_private_key_file == ""

  snapshot_name = "shirudo-ubuntu-${local.build_timestamp}"
  snapshot_labels = {
    os                 = "shirudo"
    shirudo-snapshot   = "yes"
    "shirudo/built-at" = local.build_timestamp
    "shirudo/assets"   = var.assets_release_tag
  }
}

build {
  sources = ["source.hcloud.shirudo"]

  provisioner "shell" {
    environment_vars = [
      "RELEASE_BASE_URL=${format(local.github_releases, var.kernel_repository)}",
      "KERNEL_RELEASE_TAG=${var.kernel_release_tag}",
    ]
    script  = "${path.root}/scripts/install-kernel.sh"
    timeout = "30m"
  }

  provisioner "shell" {
    inline            = ["reboot"]
    expect_disconnect = true
    skip_clean        = true
  }

  # No trailing slash: uploads the directory itself as /tmp/image.
  provisioner "file" {
    pause_before = "60s"
    source       = "${path.root}/image"
    destination  = "/tmp"
  }

  provisioner "shell" {
    environment_vars = [
      "ASSETS_BASE_URL=${format(local.github_releases, var.assets_repository)}/${var.assets_release_tag}",
      "IMAGE_DIR=/tmp/image",
      "EXTRA_PACKAGES=${join(" ", var.packages_to_install)}",
    ]
    script  = "${path.root}/scripts/configure-shirudo.sh"
    timeout = "30m"
  }

  provisioner "shell" {
    script = "${path.root}/scripts/cleanup.sh"
  }
}
