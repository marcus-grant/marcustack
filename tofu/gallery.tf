# Serves the gallery on marcusgrant.se, from its existing pull zone.
# The pull zone itself is not managed here. Only the hostname and the
# edge rules OpenTofu created are, so its settings and other rules are
# safe.
#
# Author: Marcus Grant
# Created: 2026-12-25
# License: AGPL-3.0-or-later

variable "site_pullzone_id" {
  description = "Number of the pull zone that serves the gallery pages."
  type        = number
  sensitive   = true
}

variable "site_pullzone_name" {
  description = "Name of that pull zone, without .b-cdn.net."
  type        = string
  sensitive   = true
}

# Bunny issues and renews the certificate. It checks that the name
# points at Bunny first, so the DNS record has to exist.
resource "bunnynet_pullzone_hostname" "apex" {
  pullzone    = var.site_pullzone_id
  name        = local.dns.zone
  tls_enabled = true
  force_ssl   = true

  depends_on = [bunnynet_dns_record.pullzone]
}

# Off, since personal-site serves the front page. It is kept because
# just tofu-apply refuses deletes, and it is a quick way back.
resource "bunnynet_pullzone_edgerule" "front_page" {
  enabled     = false
  pullzone    = var.site_pullzone_id
  description = "Front page to the wedding gallery (OpenTofu)"
  match_type  = "MatchAny"
  priority    = 10

  actions = [{
    type       = "Redirect"
    parameter1 = "https://${local.dns.zone}/gallery/wedding/"
    parameter2 = "302"
    parameter3 = null
  }]

  triggers = [{
    type       = "Url"
    match_type = "MatchAny"
    patterns   = ["*://${local.dns.zone}/"]
    parameter1 = null
    parameter2 = null
  }]

  depends_on = [bunnynet_pullzone_hostname.apex]
}
