variable "admin_cidr" {
  description = "Public IPv4 CIDR for SSH access to the bastion"
  type        = string
  validation {
    condition     = can(cidrnetmask(var.admin_cidr)) && !endswith(var.admin_cidr, "/0")
    error_message = "Set TF_VAR_admin_cidr to your administrative IPv4 network, e.g. 203.0.113.7/32."
  }
}

locals {
  router  = "192.168.10.10"
  monitor = "192.168.20.10"
}

resource "yandex_vpc_network" "game" {
  name = "autoforcad"

  lifecycle {
    precondition {
      condition = (
        local.config.team_count >= 1 && local.config.team_count <= 240 &&
        local.config.team_count == floor(local.config.team_count) &&
        local.config.players_count >= 1 && local.config.players_count <= 253 &&
        local.config.players_count == floor(local.config.players_count) &&
        sort([for t in local.teams : tostring(t.id)]) == sort([for id in local.ids : tostring(id)])
      )
      error_message = "Check team_count, players_count and consecutive team IDs in ansible/teams.yml."
    }
  }
}

resource "yandex_vpc_address" "jury" {
  name = "autoforcad-jury"
  external_ipv4_address {
    zone_id = local.config.zone
  }
}

resource "yandex_vpc_subnet" "public" {
  name           = "autoforcad-public"
  network_id     = yandex_vpc_network.game.id
  v4_cidr_blocks = ["192.168.10.0/24"]
  zone           = local.config.zone
}

resource "yandex_vpc_gateway" "nat" {
  name = "autoforcad-nat"
  shared_egress_gateway {}
}

resource "yandex_vpc_route_table" "private" {
  name       = "autoforcad-private"
  network_id = yandex_vpc_network.game.id
  static_route {
    destination_prefix = "0.0.0.0/0"
    gateway_id         = yandex_vpc_gateway.nat.id
  }
}

resource "yandex_vpc_subnet" "private" {
  name           = "autoforcad-private"
  network_id     = yandex_vpc_network.game.id
  v4_cidr_blocks = ["192.168.20.0/24"]
  zone           = local.config.zone
  route_table_id = yandex_vpc_route_table.private.id
}

resource "yandex_vpc_security_group" "node" {
  for_each   = toset(["jury", "private"])
  name       = "autoforcad-${each.key}"
  network_id = yandex_vpc_network.game.id

  ingress {
    protocol       = "TCP"
    port           = 22
    v4_cidr_blocks = [each.key == "jury" ? var.admin_cidr : "${local.router}/32"]
  }

  dynamic "ingress" {
    for_each = each.key == "jury" ? [1] : []
    content {
      protocol       = "UDP"
      port           = 51820
      v4_cidr_blocks = ["0.0.0.0/0"]
    }
  }

  ingress {
    protocol       = "TCP"
    port           = 9100
    v4_cidr_blocks = ["${local.monitor}/32"]
  }

  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}
