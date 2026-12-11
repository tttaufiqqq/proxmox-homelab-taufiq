terraform {
  required_version = ">= 1.5"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.80"
    }
  }
}

# The API token comes from PROXMOX_VE_API_TOKEN, never from a file in git.
provider "proxmox" {
  endpoint = "https://100.97.8.93:8006/"
  insecure = true # Proxmox ships a self-signed certificate
}

resource "proxmox_virtual_environment_container" "mysql" {
  node_name     = "taufiq"
  vm_id         = 103
  description   = "MySQL for app development"
  unprivileged  = true
  start_on_boot = true
  started       = true

  console {
    enabled   = true
    tty_count = 2
    type      = "tty"
  }

  features {
    nesting = true
  }

  cpu {
    cores = 2
  }

  memory {
    dedicated = 2048
    swap      = 512
  }

  disk {
    datastore_id = "local"
    size         = 16
  }

  network_interface {
    name   = "eth0"
    bridge = "vmbr0"
  }

  operating_system {
    template_file_id = "local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst"
    type             = "ubuntu"
  }

  initialization {
    hostname = "mysql"

    dns {
      domain  = "lan"
      servers = ["192.168.0.1", "1.1.1.1"]
    }

    ip_config {
      ipv4 {
        address = "192.168.0.53/24"
        gateway = "192.168.0.1"
      }
    }

    user_account {
      keys = [trimspace(file(pathexpand("~/.ssh/id_ed25519.pub")))]
    }
  }

  lifecycle {
    prevent_destroy = true # this holds the database
    ignore_changes = [
      operating_system[0].template_file_id,
      initialization[0].user_account,
      # /dev/net/tun is added by Ansible: Proxmox only lets root@pam set it
      device_passthrough,
    ]
  }
}
