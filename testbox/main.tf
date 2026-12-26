terraform {
  required_providers {
    yandex = {
      source  = "registry.terraform.io/yandex-cloud/yandex"
      version = "~> 0.271.0"
    }
  }
}

variable "docker_image_id" {
  type    = string
  default = null
}

variable "public_tcp_ports" {
  description = "Additional test services reachable from any IPv4 address"
  type        = set(number)
  default     = []
}

locals {
  config = yamldecode(file("${path.module}/../ansible/group_vars/all"))
  size   = local.config.sizes.vulnbox
  name   = "autoforcad-testbox"
}

provider "yandex" {
  zone = local.config.zone
}

resource "yandex_vpc_network" "test" {
  name = local.name
}

resource "yandex_vpc_subnet" "test" {
  name           = local.name
  network_id     = yandex_vpc_network.test.id
  zone           = local.config.zone
  v4_cidr_blocks = ["192.168.40.0/24"]
}

resource "yandex_vpc_security_group" "test" {
  name       = local.name
  network_id = yandex_vpc_network.test.id
  dynamic "ingress" {
    for_each = setunion([22], var.public_tcp_ports)
    content {
      protocol       = "TCP"
      port           = ingress.value
      v4_cidr_blocks = ["0.0.0.0/0"]
    }
  }
  ingress {
    protocol       = "ICMP"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "yandex_compute_instance" "test" {
  name        = local.name
  platform_id = "standard-v3"
  resources {
    cores  = local.size.cores
    memory = local.size.memory
  }
  boot_disk {
    auto_delete = true
    initialize_params {
      image_id = lookup(local.size, "image_id", coalesce(var.docker_image_id, local.config.image_id))
      type     = "network-ssd"
      size     = local.size.disk
    }
  }
  network_interface {
    subnet_id          = yandex_vpc_subnet.test.id
    security_group_ids = [yandex_vpc_security_group.test.id]
    nat                = true
  }
  metadata = {
    ssh-keys = trimspace(templatefile("${path.module}/../terraform/ssh-keys.tftpl", {
      key   = file(pathexpand("${local.config.key}.pub"))
      admin = "${path.module}/../ansible/admin.pub"
    }))
  }
}

output "ip" {
  value = yandex_compute_instance.test.network_interface[0].nat_ip_address
}
