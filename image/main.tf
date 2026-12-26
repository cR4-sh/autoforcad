terraform {
  required_providers {
    yandex = {
      source  = "registry.terraform.io/yandex-cloud/yandex"
      version = "~> 0.271.0"
    }
  }
}

locals {
  config     = yamldecode(file("${path.module}/../ansible/group_vars/all"))
  network_id = var.builder_network_id == null ? yandex_vpc_network.build[0].id : var.builder_network_id
}

variable "builder_network_id" {
  type    = string
  default = null
}

variable "vulnbox" {
  type    = bool
  default = false
}

variable "docker_image_id" {
  type    = string
  default = null
}

variable "verify_offline" {
  type    = bool
  default = false
}

variable "admin_cidr" {
  type = string
  validation {
    condition     = can(cidrnetmask(var.admin_cidr)) && !endswith(var.admin_cidr, "/0")
    error_message = "Use an administrative IPv4 CIDR for builder SSH."
  }
}

variable "builder_key" {
  type = string
}

provider "yandex" {
  zone = local.config.zone
}

resource "yandex_vpc_network" "build" {
  count = var.builder_network_id == null ? 1 : 0
  name  = "autoforcad-image"
}

resource "yandex_vpc_subnet" "build" {
  network_id     = local.network_id
  zone           = local.config.zone
  v4_cidr_blocks = ["192.168.30.0/24"]
}

resource "yandex_vpc_security_group" "build" {
  network_id = local.network_id
  ingress {
    protocol       = "TCP"
    port           = 22
    v4_cidr_blocks = [var.admin_cidr]
  }
  egress {
    protocol       = "ANY"
    v4_cidr_blocks = var.verify_offline ? ["169.254.0.0/16", "192.168.30.0/24"] : ["0.0.0.0/0"]
  }
}

resource "yandex_compute_instance" "builder" {
  name        = "autoforcad-image"
  platform_id = "standard-v3"
  resources {
    cores  = var.vulnbox ? local.config.sizes.vulnbox.cores : 2
    memory = var.vulnbox ? local.config.sizes.vulnbox.memory : 2
  }
  boot_disk {
    auto_delete = true
    initialize_params {
      image_id = coalesce(var.docker_image_id, local.config.image_id)
      type     = "network-ssd"
      size     = var.verify_offline ? local.config.sizes.vulnbox.disk : 20
    }
  }
  network_interface {
    subnet_id          = yandex_vpc_subnet.build.id
    security_group_ids = [yandex_vpc_security_group.build.id]
    nat                = true
  }
  metadata = {
    ssh-keys = trimspace(templatefile("${path.module}/../terraform/ssh-keys.tftpl", {
      key   = var.builder_key
      admin = "${path.module}/../ansible/admin.pub"
    }))
  }
}

output "builder_id" {
  value = yandex_compute_instance.builder.id
}

output "builder_ip" {
  value = yandex_compute_instance.builder.network_interface[0].nat_ip_address
}

output "disk_id" {
  value = yandex_compute_instance.builder.boot_disk[0].disk_id
}
