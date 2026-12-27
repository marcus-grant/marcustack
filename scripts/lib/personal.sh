#!/usr/bin/env bash
# scripts/lib/personal.sh
# Prepares personal-site's source as a clean git checkout of one ref:
# a branch, a tag or a commit hash. Refuses a folder that is not the top
# of its own repository, and an origin other than the one given.
# Nothing in the folder changes before those checks pass.
# Also reads the build's settings, writes the gallery list, builds the
# site with Eleventy and checks what it built.
# Reads the deploy's settings separately, so building needs none of them.
# Uploads the built site with rclone.
# Uses _cfg_get from config.sh, which must be sourced first.
# personal_upload uses _rclone_precheck and _rclone_redacted from
# upload.sh, which must be sourced first too. Building does not need it.
#
# Author: Marcus Grant
# Created: 2026-12-26
# License: AGPL-3.0-or-later

# The site's address, without a trailing slash.
PERSONAL_DOMAIN_URL="https://marcusgrant.se"

# Print one config error naming the key, never its value.
_personal_bad() {
    printf 'personal: %s\n' "$*" >&2
}

# Set the PERSONAL_* variables from FILE.
# Returns 0, or 1 naming the file or the first bad key.
personal_config() {
    local file="$1"
    local old new var
    PERSONAL_SITE_REF="" PERSONAL_CONTENT_REF=""
    PERSONAL_GALLERY_TITLE="" PERSONAL_COLLECTION="" PERSONAL_PHOTO_COUNT=""
    if [[ ! -f "${file}" ]]; then
        _personal_bad "config file not found: ${file}"
        return 1
    fi
    # An old key left in place would otherwise build main unnoticed.
    for old in site content; do
        if [[ -n "$(_cfg_get "${file}" personal "${old}_commit")" ]]; then
            _personal_bad "config [personal] ${old}_commit is replaced by" \
                "${old}_ref"
            return 1
        fi
    done
    PERSONAL_SITE_REF="$(_cfg_get "${file}" personal site_ref)"
    PERSONAL_CONTENT_REF="$(_cfg_get "${file}" personal content_ref)"
    : "${PERSONAL_SITE_REF:=main}" "${PERSONAL_CONTENT_REF:=main}"
    PERSONAL_GALLERY_TITLE="$(_cfg_get "${file}" personal gallery_title)"
    PERSONAL_COLLECTION="$(_cfg_get "${file}" output collection_name)"
    PERSONAL_PHOTO_COUNT="$(_cfg_get "${file}" source expected_count)"
    for new in site content; do
        var="PERSONAL_${new^^}_REF"
        if [[ ! "${!var}" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ ]]; then
            _personal_bad "config [personal] ${new}_ref must be a branch," \
                "tag or commit hash: letters, digits, dots, dashes," \
                "underscores and slashes, starting with a letter or digit"
            return 1
        fi
    done
    # _cfg_get keeps the backslashes of an escaped quote and the quote
    # before a trailing comment, so either character means a bad value.
    if [[ -z "${PERSONAL_GALLERY_TITLE}" ||
        "${PERSONAL_GALLERY_TITLE}" == *[\"\\]* ]]; then
        _personal_bad "config [personal] gallery_title must be plain" \
            "text, not empty, without a double quote or a backslash"
        return 1
    fi
    if [[ ! "${PERSONAL_COLLECTION}" =~ ^[A-Za-z0-9_-][A-Za-z0-9._-]*$ ]]
    then
        _personal_bad "config [output] collection_name must be letters," \
            "digits, dots, dashes and underscores, not starting with a dot"
        return 1
    fi
    if [[ ! "${PERSONAL_PHOTO_COUNT}" =~ ^[1-9][0-9]*$ ]]; then
        _personal_bad "config [source] expected_count must be a whole" \
            "number, 1 or more"
        return 1
    fi
}

# Set PERSONAL_ZONE, PERSONAL_GALLERY_ZONE and PERSONAL_STALL from FILE.
# Refuses a PERSONAL_ZONE that is one of the gallery's zones: the upload
# deletes whatever personal-site does not have, so it would lose photos.
# Returns 0, or 1 naming the file or the first bad key.
personal_deploy_config() {
    local file="$1"
    local pics key zone
    PERSONAL_ZONE="" PERSONAL_GALLERY_ZONE="" PERSONAL_STALL=""
    if [[ ! -f "${file}" ]]; then
        _personal_bad "config file not found: ${file}"
        return 1
    fi
    PERSONAL_ZONE="$(_cfg_get "${file}" tofu personal_zone_name)"
    PERSONAL_GALLERY_ZONE="$(_cfg_get "${file}" deploy site_zone)"
    pics="$(_cfg_get "${file}" deploy pics_zone)"
    PERSONAL_STALL="$(_cfg_get "${file}" deploy rclone_stall_seconds)"
    : "${PERSONAL_STALL:=10}"
    # The same rule as _tofu_config in tofu.sh, which creates the zone.
    if [[ ! "${PERSONAL_ZONE}" =~ ^[a-z0-9-]{4,}$ ]]; then
        _personal_bad "config [tofu] personal_zone_name must be 4 or more" \
            "lower case letters, digits and dashes"
        return 1
    fi
    for key in site_zone pics_zone; do
        zone="${PERSONAL_GALLERY_ZONE}"
        [[ "${key}" == "pics_zone" ]] && zone="${pics}"
        # A missing or misread name would pass the comparison below.
        if [[ ! "${zone}" =~ ^[A-Za-z0-9-]+$ ]]; then
            _personal_bad "config [deploy] ${key} must be letters, digits" \
                "and dashes"
            return 1
        fi
        # PERSONAL_ZONE has no capitals, so this ignores case.
        if [[ "${zone,,}" == "${PERSONAL_ZONE}" ]]; then
            _personal_bad "config [tofu] personal_zone_name must not be" \
                "the same zone as [deploy] ${key}"
            return 1
        fi
    done
    if [[ ! "${PERSONAL_STALL}" =~ ^[1-9][0-9]*$ ]]; then
        _personal_bad "config [deploy] rclone_stall_seconds must be a" \
            "whole number, 1 or more"
        return 1
    fi
}

# Write the gallery list from the PERSONAL_* variables to FILE.
# Its shape is defined by personal-site, in doc/design/gallery-index.md.
# Returns 0, or 1 naming FILE when it cannot be written.
personal_gallery_index() {
    local file="$1"
    if ! jq -n \
        --arg title "${PERSONAL_GALLERY_TITLE}" \
        --arg url "${PERSONAL_DOMAIN_URL}/gallery/${PERSONAL_COLLECTION}/" \
        --argjson count "${PERSONAL_PHOTO_COUNT}" \
        '[{title: $title, url: $url, photo_count: $count}]' \
        >"${file}"; then
        _personal_bad "cannot write gallery index: ${file}"
        return 1
    fi
}

# Oldest Node personal-site supports. npm only warns on an older one.
PERSONAL_NODE_MAJOR=22
PERSONAL_NODE_MINOR=13

# Build personal-site in SITE from CONTENT, with the gallery list INDEX.
# Uses neither personal-site's just recipes nor --output, so the output
# is SITE/_site. An npm warning is not a failure.
# Returns 0, or 1 naming what failed.
personal_build() {
    local site="$1" content="$2" index="$3" version status=0
    local minimum="${PERSONAL_NODE_MAJOR}.${PERSONAL_NODE_MINOR}"
    if ! command -v node >/dev/null 2>&1; then
        _personal_bad "node not found; personal-site needs ${minimum}" \
            "or newer"
        return 1
    fi
    version="$(node --version)" || version=""
    if [[ ! "${version}" =~ ^v([0-9]+)\.([0-9]+)\. ]] ||
        ((10#${BASH_REMATCH[1]} < PERSONAL_NODE_MAJOR ||
            (10#${BASH_REMATCH[1]} == PERSONAL_NODE_MAJOR &&
                10#${BASH_REMATCH[2]} < PERSONAL_NODE_MINOR))); then
        _personal_bad "node must be ${minimum} or newer, found:" \
            "${version:-nothing}"
        return 1
    fi
    if ! command -v uv >/dev/null 2>&1; then
        _personal_bad "uv not found; personal-site names its stylesheets" \
            "with it"
        return 1
    fi
    (
        cd "${site}" || exit 1
        npm ci || exit 2
        CONTENT_PATH="${content}" GALLERY_INDEX_PATH="${index}" \
            npx --no-install @11ty/eleventy || exit 3
    ) || status=$?
    case "${status}" in
    0) return 0 ;;
    1) _personal_bad "cannot enter site folder: ${site}" ;;
    2) _personal_bad "npm ci failed in ${site}" ;;
    *) _personal_bad "eleventy failed in ${site}" ;;
    esac
    return 1
}

# Check the built site in OUT, the _site folder, for PERSONAL_COLLECTION.
# Both index pages must have content, the gallery page must link to the
# collection, and every linked /css/ file must exist, at least one.
# Nothing may sit at an address that belongs to the gallery's zones: it
# would be built and never be served.
# Returns 0, or 1 naming the first problem.
personal_verify() {
    local out="$1" page href path extra found=0
    local url="${PERSONAL_DOMAIN_URL}/gallery/${PERSONAL_COLLECTION}/"
    for page in "${out}/index.html" "${out}/gallery/index.html"; do
        if [[ ! -s "${page}" ]]; then
            _personal_bad "missing or empty: ${page}"
            return 1
        fi
    done
    # The slash after gallery makes find enter it even as a symlink.
    if ! extra="$(find "${out}/gallery/" -mindepth 1 -maxdepth 1 \
        ! -name index.html -print -quit)"; then
        _personal_bad "cannot list ${out}/gallery"
        return 1
    fi
    if [[ -n "${extra}" ]]; then
        _personal_bad "belongs to the gallery's zones, would never be" \
            "served: ${extra}"
        return 1
    fi
    for path in "${out}/galleries" "${out}/pics"; do
        # -e is false for a broken symlink.
        if [[ -e "${path}" || -L "${path}" ]]; then
            _personal_bad "belongs to the gallery's zones, would never be" \
                "served: ${path}"
            return 1
        fi
    done
    # An empty gallery list builds without error; this catches it.
    if ! grep -qF -- "href=\"${url}\"" "${out}/gallery/index.html"; then
        _personal_bad "gallery page does not link to ${url}"
        return 1
    fi
    while IFS= read -r href; do
        path="${href#href=\"}"
        path="${path%\"}"
        path="${path%%[?#]*}"
        if [[ ! -f "${out}${path}" ]]; then
            _personal_bad "linked stylesheet missing: ${out}${path}"
            return 1
        fi
        found=1
    done < <(grep -rhoE --include='*.html' 'href="/css/[^"]*"' \
        "${out}" | sort -u)
    if ((found == 0)); then
        _personal_bad "no page links a stylesheet under /css/: ${out}"
        return 1
    fi
}

# Upload the built site in OUT with rclone, using its config file CONF.
# Args: OUT CONF ZONE GALLERY_ZONE STALL DRY.
# All of it goes to ZONE, except the gallery page, which the gallery's
# site zone GALLERY_ZONE serves. STALL is rclone's timeout in seconds.
# DRY is 1 to change nothing, 0 to upload.
# Returns 0, or 1 at the first failure; later calls are not made.
personal_upload() {
    local out="$1" conf="$2" zone="$3" gallery_zone="$4" stall="$5" dry="$6"
    local page="gallery/index.html"
    # Anything else could be a dry run misspelled.
    if [[ "${dry}" != "0" && "${dry}" != "1" ]]; then
        _personal_bad "DRY must be 0 or 1"
        return 1
    fi
    # Without a zone the sync would reach the top level of the remote.
    if [[ -z "${zone}" || -z "${gallery_zone}" ]]; then
        _personal_bad "upload needs both zone names; one is empty"
        return 1
    fi
    _rclone_precheck "${conf}" || return 1
    personal_verify "${out}" || return 1
    local -a flags=(--checksum --config "${conf}"
        --contimeout "${stall}s" --timeout "${stall}s")
    [[ "${dry}" == "0" ]] || flags+=(--dry-run)
    # Never add --include: rclone does not define the order when it is
    # mixed with --exclude, and the gallery page then lands in ZONE.
    local -a skip=(--exclude "/gallery/**" --exclude .gitkeep)
    # The order matters: stylesheets are in place before a page names
    # them, and only the last call deletes anything.
    _rclone_redacted "${zone}" copy "${flags[@]}" "${skip[@]}" \
        --exclude "*.html" "${out}" "personal:${zone}" || return 1
    _rclone_redacted "${zone}" copy "${flags[@]}" "${skip[@]}" \
        "${out}" "personal:${zone}" || return 1
    # copyto, never sync: a sync here would delete the galleries.
    _rclone_redacted "${gallery_zone}" copyto "${flags[@]}" \
        "${out}/${page}" "site:${gallery_zone}/${page}" || return 1
    _rclone_redacted "${zone}" sync "${flags[@]}" "${skip[@]}" \
        "${out}" "personal:${zone}" || return 1
}

# Run git so a login request fails instead of prompting.
# Exits with git's status.
_personal_git() {
    GIT_TERMINAL_PROMPT=0 git "$@"
}

# Print the commit REF names in the clone DIR of URL, after a fetch.
# REF is a commit hash of 7 to 40 digits, else a branch or tag of
# origin. A bare name never goes to rev-parse: it would find the clone's
# own branch, which stays where it was first cloned.
# Returns 0, or 1 naming REF and URL when it names nothing or is
# both a branch and a tag on different commits.
_personal_resolve() {
    local dir="$1" url="$2" ref="$3" found branch tag
    if [[ "${ref}" =~ ^[0-9a-f]{7,40}$ ]]; then
        # A ref of the same name would win, so the prefix must match.
        found="$(_personal_git -C "${dir}" rev-parse --verify --quiet \
            "${ref}^{commit}")" || found=""
        if [[ -n "${found}" && "${found}" == "${ref}"* ]]; then
            printf '%s\n' "${found}"
            return 0
        fi
    fi
    branch="$(_personal_git -C "${dir}" rev-parse --verify --quiet \
        "refs/remotes/origin/${ref}^{commit}")" || branch=""
    tag="$(_personal_git -C "${dir}" rev-parse --verify --quiet \
        "refs/tags/${ref}^{commit}")" || tag=""
    if [[ -n "${branch}" && -n "${tag}" && "${branch}" != "${tag}" ]]; then
        echo "personal: ${ref} is both a branch and a tag at ${url}," \
            "on different commits" >&2
        return 1
    fi
    if [[ -z "${branch}${tag}" ]]; then
        echo "personal: no commit, branch or tag ${ref} at ${url}" >&2
        return 1
    fi
    printf '%s\n' "${branch:-${tag}}"
}

# Leave DIR as a clean checkout of REF from URL, cloning if absent.
# Returns 0, or 1 naming what failed on stderr.
personal_checkout() {
    local dir="$1" url="$2" ref="$3" resolved top origin commit
    if [[ ! -e "${dir}" ]]; then
        mkdir -p "$(dirname "${dir}")" || return 1
        if ! _personal_git clone -q "${url}" "${dir}"; then
            echo "personal: clone failed: ${url}" >&2
            return 1
        fi
    fi
    if ! resolved="$(cd "${dir}" && pwd -P)"; then
        echo "personal: cannot enter ${dir}" >&2
        return 1
    fi
    top="$(_personal_git -C "${dir}" rev-parse --show-toplevel \
        2>/dev/null)" || top=""
    if [[ "${top}" != "${resolved}" ]]; then
        echo "personal: not the top of its own repository: ${dir}" >&2
        return 1
    fi
    origin="$(_personal_git -C "${dir}" config --get remote.origin.url)" ||
        origin=""
    if [[ "${origin}" != "${url}" ]]; then
        echo "personal: origin of ${dir} is not ${url}" >&2
        return 1
    fi
    # --force and --prune-tags follow moved and deleted tags; --prune
    # drops deleted branches.
    if ! _personal_git -C "${dir}" fetch -q --force --prune --tags \
        --prune-tags origin; then
        echo "personal: fetch failed: ${url}" >&2
        return 1
    fi
    commit="$(_personal_resolve "${dir}" "${url}" "${ref}")" || return 1
    if ! _personal_git -C "${dir}" checkout -q --force --detach \
        "${commit}"; then
        echo "personal: checkout failed: ${commit}" >&2
        return 1
    fi
    if ! _personal_git -C "${dir}" clean -q -ffdx; then
        echo "personal: clean failed: ${dir}" >&2
        return 1
    fi
}
