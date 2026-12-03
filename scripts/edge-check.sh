#!/usr/bin/env bash
# Read-only check that the edge revalidates gallery HTML and caches
# content-addressed assets. Runs by hand; the deploy does not call it.
#
# Author: Marcus Grant
# Created: 2026-12-02
# License: AGPL-3.0-or-later
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
source "${REPO_ROOT}/scripts/lib/config.sh"
source "${REPO_ROOT}/scripts/lib/edge.sh"

CONFIG_DEFAULT="${XDG_CONFIG_HOME:-${HOME}/.config}/marcustack/config.toml"
load_config "${MARCUSTACK_CONFIG:-${CONFIG_DEFAULT}}"

edge_check_gallery
