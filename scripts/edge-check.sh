#!/usr/bin/env bash
# Read-only check that the edge revalidates HTML and caches
# content-addressed assets, for the gallery and for personal-site.
# Runs by hand; no deploy calls it.
#
# Author: Marcus Grant
# Created: 2026-12-02
# License: AGPL-3.0-or-later
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
source "${REPO_ROOT}/scripts/lib/config.sh"
source "${REPO_ROOT}/scripts/lib/edge.sh"
# For PERSONAL_DOMAIN_URL only.
source "${REPO_ROOT}/scripts/lib/personal.sh"

CONFIG_DEFAULT="${XDG_CONFIG_HOME:-${HOME}/.config}/marcustack/config.toml"
load_config "${MARCUSTACK_CONFIG:-${CONFIG_DEFAULT}}"

# Both run, even when the first one fails.
STATUS=0
edge_check_gallery || STATUS=1
edge_check_personal "${PERSONAL_DOMAIN_URL}/" \
    "${CFG_EDGE_ASSET_MIN_AGE}" "${CFG_EDGE_TIMEOUT_SECONDS}" || STATUS=1
exit "${STATUS}"
