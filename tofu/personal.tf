# The storage zone for personal-site, and the edge rule that serves it.
#
# Author: Marcus Grant
# Created: 2026-12-25
# License: AGPL-3.0-or-later

variable "personal_zone_name" {
  description = "Name of personal-site's storage zone. Never changes."
  type        = string
  sensitive   = true
}

# Same tier and regions as the gallery's site zone.
# Bunny can add regions later but never remove one, and the name, tier
# and type are permanent.
resource "bunnynet_storage_zone" "personal" {
  name                = var.personal_zone_name
  type                = "S3"
  zone_tier           = "Edge"
  region              = "DE"
  replication_regions = ["NY"]

  lifecycle {
    prevent_destroy = true
  }
}

# Fetches matching addresses from the zone above, not the pull zone's
# own origin. It covers one unused path, to prove that this works.
resource "bunnynet_pullzone_edgerule" "personal_origin" {
  enabled     = true
  pullzone    = var.site_pullzone_id
  description = "Serve personal-site from its zone (OpenTofu)"
  match_type  = "MatchAny"
  priority    = 20

  # Bunny wants the zone's number first, then its name.
  actions = [{
    type       = "OriginStorage"
    parameter1 = tostring(bunnynet_storage_zone.personal.id)
    parameter2 = bunnynet_storage_zone.personal.name
    parameter3 = null
  }]

  triggers = [{
    type       = "Url"
    match_type = "MatchAny"
    patterns   = ["*://${local.dns.zone}/origin-test/*"]
    parameter1 = null
    parameter2 = null
  }]
}
