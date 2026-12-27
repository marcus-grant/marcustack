#!/usr/bin/env bash
# Builds personal-site from the refs in the config and checks the
# result: build, dry-run or deploy.
# build stops there. dry-run then shows what an upload would change, and
# deploy uploads. Those two pass the path of rclone's config file along
# and never read it.
#
# Author: Marcus Grant
# Created: 2026-12-27
# License: AGPL-3.0-or-later
set -euo pipefail

usage() {
    echo "usage: personal.sh build|dry-run|deploy" >&2
    exit 2
}

[[ "$#" -eq 1 ]] || usage
ACTION="$1"
case "${ACTION}" in
build | dry-run | deploy) ;;
*) usage ;;
esac

SITE_URL="https://github.com/marcus-grant/personal-site.git"
CONTENT_URL="https://github.com/marcus-grant/personal-site-content.git"

REPO_ROOT="$(git rev-parse --show-toplevel)"
source "${REPO_ROOT}/scripts/lib/config.sh"
source "${REPO_ROOT}/scripts/lib/output.sh"
source "${REPO_ROOT}/scripts/lib/stage.sh"
source "${REPO_ROOT}/scripts/lib/upload.sh"
source "${REPO_ROOT}/scripts/lib/personal.sh"

IS_TTY=0
[[ -t 2 ]] && IS_TTY=1
output_init "${IS_TTY}"

CONFIG_DIR="${XDG_CONFIG_HOME:-${HOME}/.config}/marcustack"
CONFIG="${MARCUSTACK_CONFIG:-${CONFIG_DIR}/config.toml}"
# The file the gallery deploy uses.
RCLONE_CONF="${CONFIG_DIR}/gallery/rclone.conf"
personal_config "${CONFIG}" || exit 1
# Checked now, so a missing setting stops the run before the checkouts.
if [[ "${ACTION}" != "build" ]]; then
    personal_deploy_config "${CONFIG}" || exit 1
    _rclone_precheck "${RCLONE_CONF}" || exit 1
fi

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

if [[ "${ACTION}" == "build" ]]; then
    output_emit personal success "built $(cd "${SITE}/_site" && pwd -P)"
    exit 0
fi

DRY=1
DONE="dry run finished, nothing changed"
if [[ "${ACTION}" == "deploy" ]]; then
    DRY=0
    DONE="deployed"
fi
run_stage personal-upload -- personal_upload "${SITE}/_site" \
    "${RCLONE_CONF}" "${PERSONAL_ZONE}" "${PERSONAL_GALLERY_ZONE}" \
    "${PERSONAL_STALL}" "${DRY}"
halt_on_failure personal

output_emit personal success "${DONE}"
