variable "proxmox_endpoint" {
  type    = string
  default = "https://100.97.8.93:8006/"
}

variable "node_name" {
  type    = string
  default = "taufiq"
}

variable "vm_id" {
  type    = number
  default = 100
}

variable "hostname" {
  type    = string
  default = "postgres"
}

variable "ip_address" {
  type    = string
  default = "192.168.0.50"
}

variable "template" {
  type    = string
  default = "local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst"
}

variable "ssh_public_key" {
  type    = string
  default = "~/.ssh/id_ed25519.pub"
}
