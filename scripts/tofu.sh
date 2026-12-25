#!/usr/bin/env bash
# Runs one OpenTofu action on tofu/: init, plan or apply.
# Run by hand by the maintainer; no pipeline or deploy calls it.
#
# Author: Marcus Grant
# Created: 2026-12-25
# License: AGPL-3.0-or-later
set -euo pipefail

if [[ "$#" -ne 1 ]]; then
    echo "usage: tofu.sh init|plan|apply" >&2
    exit 2
fi

REPO_ROOT="$(git rev-parse --show-toplevel)"
source "${REPO_ROOT}/scripts/lib/config.sh"
source "${REPO_ROOT}/scripts/lib/tofu.sh"

CONFIG_DIR="${XDG_CONFIG_HOME:-${HOME}/.config}/marcustack"
tofu_run "$1" "${REPO_ROOT}/tofu" "${CONFIG_DIR}/tofu" \
    "${MARCUSTACK_CONFIG:-${CONFIG_DIR}/config.toml}"
