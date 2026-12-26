terraform {
  required_version = ">= 1.4"
  required_providers {
    yandex = {
      source  = "registry.terraform.io/yandex-cloud/yandex"
      version = "~> 0.271.0"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

variable "docker_image_id" {
  description = "Private Docker image produced by ./deploy.sh image"
  type        = string
  default     = null
}

variable "vulnbox_image_id" {
  description = "Private image with the prebuilt game services"
  type        = string
  default     = null
}

locals {
  config       = yamldecode(file("${path.module}/../ansible/group_vars/all"))
  teams        = yamldecode(file("${path.module}/../ansible/teams.yml")).teams
  ids          = range(1, local.config.team_count + 1)
  docker_image = coalesce(var.docker_image_id, local.config.image_id)
  images = {
    jury       = local.config.image_id
    forcad     = local.docker_image
    monitoring = local.docker_image
    vulnbox    = coalesce(var.vulnbox_image_id, local.docker_image)
  }
  nodes = merge({
    jury       = "jury"
    forcad     = "forcad"
    monitoring = "monitoring"
  }, { for id in local.ids : "vlnbx_${id}" => "vulnbox" })
  jury_ip     = yandex_vpc_address.jury.external_ipv4_address[0].address
  private_ips = { for name, vm in yandex_compute_instance.node : name => vm.network_interface[0].ip_address }
}

provider "yandex" {
  zone = local.config.zone
}

resource "yandex_compute_instance" "node" {
  for_each    = local.nodes
  name        = "autoforcad-${replace(each.key, "_", "-")}"
  platform_id = "standard-v3"
  zone        = local.config.zone

  resources {
    cores  = local.config.sizes[each.value].cores
    memory = local.config.sizes[each.value].memory
  }

  boot_disk {
    initialize_params {
      image_id = lookup(local.config.sizes[each.value], "image_id", local.images[each.value])
      size     = local.config.sizes[each.value].disk
      type     = "network-ssd"
    }
  }

  network_interface {
    subnet_id      = each.key == "jury" ? yandex_vpc_subnet.public.id : yandex_vpc_subnet.private.id
    nat            = each.key == "jury"
    nat_ip_address = each.key == "jury" ? local.jury_ip : null
    security_group_ids = [
      yandex_vpc_security_group.node[each.key == "jury" ? "jury" : "private"].id
    ]
    ip_address = each.key == "jury" ? local.router : each.key == "monitoring" ? local.monitor : null
  }

  metadata = {
    ssh-keys = trimspace(templatefile("${path.module}/ssh-keys.tftpl", {
      key   = file(pathexpand("${local.config.key}.pub"))
      admin = "${path.module}/../ansible/admin.pub"
    }))
  }
}

resource "local_file" "inventory" {
  filename        = "${path.module}/../ansible/hosts"
  file_permission = "0600"
  content = templatefile("${path.module}/inventory.tpl", {
    public = local.jury_ip
    ips    = local.private_ips
    ids    = local.ids
  })
}

resource "local_file" "ssh" {
  filename        = "${path.module}/../ansible/ssh_config"
  file_permission = "0600"
  content = templatefile("${path.module}/ssh_config.tpl", {
    public = local.jury_ip
    ips    = local.private_ips
    key    = pathexpand(local.config.key)
    dir    = abspath("${path.module}/../ansible")
  })
}

output "jury_ip" {
  value = local.jury_ip
}
