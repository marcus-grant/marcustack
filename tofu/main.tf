# OpenTofu setup for the marcustack resources on Bunny.
# Run it through just tofu-init, tofu-plan and tofu-apply only.
#
# Author: Marcus Grant
# Created: 2026-12-25
# License: AGPL-3.0-or-later

terraform {
  required_version = "~> 1.13"

  required_providers {
    # Versions before 0.21.0 could write credentials to debug logs.
    bunnynet = {
      source  = "BunnyWay/bunnynet"
      version = "0.21.1"
    }
  }

  # just tofu-init sets the path, which is outside the repository.
  backend "local" {}

  # The passphrase comes from pass, through the environment.
  # Without it, OpenTofu refuses to read or write any state or plan.
  encryption {
    method "aes_gcm" "state" {
      keys = key_provider.pbkdf2.state
    }

    state {
      method   = method.aes_gcm.state
      enforced = true
    }

    plan {
      method   = method.aes_gcm.state
      enforced = true
    }
  }
}

# The API key comes from BUNNYNET_API_KEY, never from this file.
provider "bunnynet" {}