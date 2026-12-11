terraform {
  required_version = ">= 1.5"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.80"
    }
  }
}

# The API token comes from PROXMOX_VE_API_TOKEN (see ../.env), never from a file in git.
provider "proxmox" {
  endpoint = var.proxmox_endpoint
  insecure = true # Proxmox ships a self-signed certificate
}

resource "proxmox_virtual_environment_container" "postgres" {
  node_name     = var.node_name
  vm_id         = var.vm_id
  description   = "PostgreSQL for app development"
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
    template_file_id = var.template
    type             = "ubuntu"
  }

  initialization {
    hostname = var.hostname

    dns {
      domain  = "lan"
      servers = ["192.168.0.1", "1.1.1.1"]
    }

    ip_config {
      ipv4 {
        address = "${var.ip_address}/24"
        gateway = "192.168.0.1"
      }
    }

    user_account {
      keys = [trimspace(file(pathexpand(var.ssh_public_key)))]
    }
  }

  lifecycle {
    prevent_destroy = true # this holds the database
    ignore_changes = [
      # only used at creation time, and not readable back from an imported container
      operating_system[0].template_file_id,
      initialization[0].user_account,
      # /dev/net/tun is added by Ansible: Proxmox only lets root@pam set it
      device_passthrough,
    ]
  }
}
