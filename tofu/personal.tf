# The storage zone for personal-site, and the edge rules that serve it.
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

locals {
  personal_url = "*://${local.dns.zone}"
}

# Fetches every address on the domain from the zone above, except the
# galleries and photos, which stay on the pull zone's own origin.
# The exclusions name the host. A bare */gallery/* would also match
# deeper paths, such as /post/gallery/.
resource "bunnynet_pullzone_edgerule" "personal_origin" {
  enabled     = true
  pullzone    = var.site_pullzone_id
  description = "Serve personal-site from its zone (OpenTofu)"
  match_type  = "MatchAll"
  priority    = 20

  # Bunny wants the zone's number first, then its name.
  actions = [{
    type       = "OriginStorage"
    parameter1 = tostring(bunnynet_storage_zone.personal.id)
    parameter2 = bunnynet_storage_zone.personal.name
    parameter3 = null
  }]

  triggers = [
    {
      type       = "Url"
      match_type = "MatchAny"
      patterns   = ["${local.personal_url}/*"]
      parameter1 = null
      parameter2 = null
    },
    {
      type       = "Url"
      match_type = "MatchNone"
      patterns = [
        "${local.personal_url}/gallery",
        "${local.personal_url}/gallery/*",
        "${local.personal_url}/galleries/*",
        "${local.personal_url}/pics/*",
      ]
      parameter1 = null
      parameter2 = null
    },
  ]
}

# HTML keeps its address between builds, so it is never served stale.
# Everything outside the excluded folders counts as HTML. That catches
# addresses without a final slash too. Bunny allows five patterns here.
resource "bunnynet_pullzone_edgerule" "personal_html" {
  enabled     = true
  pullzone    = var.site_pullzone_id
  description = "Revalidate personal-site HTML (OpenTofu)"
  match_type  = "MatchAll"
  priority    = 30

  actions = [
    {
      type       = "OverrideCacheTime"
      parameter1 = "0"
      parameter2 = null
      parameter3 = null
    },
    {
      type       = "OverrideBrowserCacheTime"
      parameter1 = "0"
      parameter2 = null
      parameter3 = null
    },
  ]

  triggers = [
    {
      type       = "Url"
      match_type = "MatchAny"
      patterns   = ["${local.personal_url}/*"]
      parameter1 = null
      parameter2 = null
    },
    {
      type       = "Url"
      match_type = "MatchNone"
      patterns = [
        "${local.personal_url}/css/*",
        "${local.personal_url}/asset/*",
        "${local.personal_url}/gallery/*",
        "${local.personal_url}/galleries/*",
        "${local.personal_url}/pics/*",
      ]
      parameter1 = null
      parameter2 = null
    },
  ]
}

# The gallery list page, which the exclusions above leave out and the
# hand-made gallery rule does not match.
resource "bunnynet_pullzone_edgerule" "gallery_list_html" {
  enabled     = true
  pullzone    = var.site_pullzone_id
  description = "Revalidate the gallery list page (OpenTofu)"
  match_type  = "MatchAny"
  priority    = 40

  actions = bunnynet_pullzone_edgerule.personal_html.actions

  triggers = [{
    type       = "Url"
    match_type = "MatchAny"
    patterns   = ["${local.personal_url}/gallery/"]
    parameter1 = null
    parameter2 = null
  }]
}
