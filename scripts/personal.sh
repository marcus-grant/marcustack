#!/usr/bin/env bash
# Builds personal-site from the refs in the config and checks the
# result. It uploads nothing and reads no credential.
#
# Author: Marcus Grant
# Created: 2026-12-27
# License: AGPL-3.0-or-later
set -euo pipefail

if [[ "$#" -ne 0 ]]; then
    echo "usage: personal.sh" >&2
    exit 2
fi

SITE_URL="https://github.com/marcus-grant/personal-site.git"
CONTENT_URL="https://github.com/marcus-grant/personal-site-content.git"

REPO_ROOT="$(git rev-parse --show-toplevel)"
source "${REPO_ROOT}/scripts/lib/config.sh"
source "${REPO_ROOT}/scripts/lib/output.sh"
source "${REPO_ROOT}/scripts/lib/stage.sh"
source "${REPO_ROOT}/scripts/lib/personal.sh"

IS_TTY=0
[[ -t 2 ]] && IS_TTY=1
output_init "${IS_TTY}"

CONFIG_DEFAULT="${XDG_CONFIG_HOME:-${HOME}/.config}/marcustack/config.toml"
personal_config "${MARCUSTACK_CONFIG:-${CONFIG_DEFAULT}}" || exit 1

CACHE="${XDG_CACHE_HOME:-${HOME}/.cache}/marcustack"
SITE="${CACHE}/personal-site"
CONTENT="${CACHE}/personal-site-content"

STAGE_RUN_DIR="${REPO_ROOT}/runs/$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "${STAGE_RUN_DIR}"
export STAGE_RUN_DIR
INDEX="${STAGE_RUN_DIR}/gallery-index.json"

run_stage site-checkout -- personal_checkout \
    "${SITE}" "${SITE_URL}" "${PERSONAL_SITE_REF}"
run_stage content-checkout -- personal_checkout \
    "${CONTENT}" "${CONTENT_URL}" "${PERSONAL_CONTENT_REF}"
run_stage gallery-index -- personal_gallery_index "${INDEX}"
halt_on_failure personal

# The commits are known only now, from what the checkouts landed on.
SITE_HEAD="$(git -C "${SITE}" rev-parse HEAD)"
CONTENT_HEAD="$(git -C "${CONTENT}" rev-parse HEAD)"
output_emit personal info \
    "personal-site ${PERSONAL_SITE_REF} ${SITE_HEAD:0:12}," \
    "content ${PERSONAL_CONTENT_REF} ${CONTENT_HEAD:0:12}"

run_stage personal-build -- personal_build "${SITE}" "${CONTENT}" "${INDEX}"
halt_on_failure personal

run_stage personal-verify -- personal_verify "${SITE}/_site"
halt_on_failure personal

output_emit personal success "built $(cd "${SITE}/_site" && pwd -P)"
