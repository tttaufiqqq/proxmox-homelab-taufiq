resource "proxmox_virtual_environment_container" "homepage" {
  node_name     = "taufiq"
  vm_id         = 102
  description   = "Homepage dashboard"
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
    cores = 1
  }

  memory {
    dedicated = 1024
    swap      = 512
  }

  disk {
    datastore_id = "local"
    size         = 8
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
    hostname = "homepage"

    dns {
      domain  = "lan"
      servers = ["192.168.0.1", "1.1.1.1"]
    }

    ip_config {
      ipv4 {
        address = "192.168.0.52/24"
        gateway = "192.168.0.1"
      }
    }

    user_account {
      keys = [trimspace(file(pathexpand("~/.ssh/id_ed25519.pub")))]
    }
  }

  lifecycle {
    ignore_changes = [
      operating_system[0].template_file_id,
      initialization[0].user_account,
      # /dev/net/tun is added by Ansible: Proxmox only lets root@pam set it
      device_passthrough,
      # keyctl, needed by Docker, is set by Ansible: root@pam only
      features,
    ]
  }
}
