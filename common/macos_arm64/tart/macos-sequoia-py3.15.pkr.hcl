# Optional Packer template to bake a ready-to-clone Tart macOS ARM64 base VM
# with isolated uv + Python 3.15.3 + Bazelisk + delocate pre-installed.
#
# Usage (on an Apple Silicon Mac with packer + tart installed):
#   cd common/macos_arm64/tart
#   packer init macos-sequoia-py3.15.pkr.hcl
#   packer build macos-sequoia-py3.15.pkr.hcl
#
# Then pass `--vm-image macos-sequoia-py3.15` to scripts/build-macos-tart.sh.

packer {
  required_plugins {
    tart = {
      version = ">= 1.12.0"
      source  = "github.com/cirruslabs/tart"
    }
  }
}

variable "base_image" {
  type    = string
  default = "ghcr.io/cirruslabs/macos-sequoia-xcode:16.3"
}

variable "vm_name" {
  type    = string
  default = "macos-sequoia-py3.15"
}

variable "cpu_count" {
  type    = number
  default = 8
}

variable "memory_gb" {
  type    = number
  default = 16
}

variable "disk_size_gb" {
  type    = number
  default = 200
}

variable "deployment_target" {
  type    = string
  default = "12.0"
}

source "tart-cli" "macos_py315" {
  vm_base_name = var.base_image
  vm_name      = var.vm_name
  cpu_count    = var.cpu_count
  memory_gb    = var.memory_gb
  disk_size_gb = var.disk_size_gb
  ssh_username = "admin"
  ssh_password = "admin"
  ssh_timeout  = "180s"
  headless     = true
}

build {
  sources = ["source.tart-cli.macos_py315"]

  provisioner "file" {
    source      = "../lib"
    destination = "/tmp/macos-arm64-lib"
  }

  provisioner "file" {
    source      = "prepare-guest.sh"
    destination = "/tmp/prepare-guest.sh"
  }

  provisioner "shell" {
    environment_vars = [
      "MACOSX_DEPLOYMENT_TARGET=${var.deployment_target}",
    ]
    inline = [
      "mkdir -p /tmp/macos-arm64-tart",
      "mv /tmp/prepare-guest.sh /tmp/macos-arm64-tart/prepare-guest.sh",
      "chmod +x /tmp/macos-arm64-tart/prepare-guest.sh /tmp/macos-arm64-lib/*.sh",
      "mkdir -p /tmp/macos-arm64-root/common/macos_arm64",
      "mv /tmp/macos-arm64-lib /tmp/macos-arm64-root/common/macos_arm64/lib",
      "mv /tmp/macos-arm64-tart /tmp/macos-arm64-root/common/macos_arm64/tart",
      "/tmp/macos-arm64-root/common/macos_arm64/tart/prepare-guest.sh",
      "rm -rf /tmp/macos-arm64-root /tmp/tf-runtimes-work",
    ]
  }
}
