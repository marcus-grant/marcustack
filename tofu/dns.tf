# The DNS records marcustack owns, one per entry in dns-record.json.
# Other records in the zone belong to other systems. OpenTofu does not
# know about them, so it can neither change nor delete them.
#
# Author: Marcus Grant
# Created: 2026-12-25
# License: AGPL-3.0-or-later

locals {
  dns = jsondecode(file("${path.module}/dns-record.json"))
}

# Read-only lookup of the zone's ID. It is a data source on purpose:
# as a resource, a change or a destroy would reach the whole zone.
data "bunnynet_dns_zone" "main" {
  domain = local.dns.zone
}

resource "bunnynet_dns_record" "main" {
  for_each = {
    for label, r in local.dns.records : label => r if r.type != "PullZone"
  }

  zone     = data.bunnynet_dns_zone.main.id
  name     = each.value.name
  type     = each.value.type
  value    = each.value.value
  ttl      = try(each.value.ttl, null)
  priority = try(each.value.priority, null)
  flags    = try(each.value.flags, null)
  tag      = try(each.value.tag, null)
}

# Bunny stores the pull zone's name as the value of such a record.
resource "bunnynet_dns_record" "pullzone" {
  for_each = {
    for label, r in local.dns.records : label => r if r.type == "PullZone"
  }

  zone        = data.bunnynet_dns_zone.main.id
  name        = each.value.name
  type        = each.value.type
  value       = var.site_pullzone_name
  pullzone_id = var.site_pullzone_id
  ttl         = try(each.value.ttl, null)
}
