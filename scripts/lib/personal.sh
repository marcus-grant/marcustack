#!/usr/bin/env bash
# scripts/lib/personal.sh
# Prepares personal-site's source as a clean git checkout of one commit.
# Refuses a folder that is not the top of its own repository, an origin
# other than the one given, and a commit that is not on origin/main.
# Nothing in the folder changes before those checks pass.
# Also reads the build's settings and writes the gallery list.
# Uses _cfg_get from config.sh, which must be sourced first.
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
    PERSONAL_SITE_COMMIT="" PERSONAL_CONTENT_COMMIT=""
    PERSONAL_GALLERY_TITLE="" PERSONAL_COLLECTION="" PERSONAL_PHOTO_COUNT=""
    if [[ ! -f "${file}" ]]; then
        _personal_bad "config file not found: ${file}"
        return 1
    fi
    PERSONAL_SITE_COMMIT="$(_cfg_get "${file}" personal site_commit)"
    PERSONAL_CONTENT_COMMIT="$(_cfg_get "${file}" personal content_commit)"
    PERSONAL_GALLERY_TITLE="$(_cfg_get "${file}" personal gallery_title)"
    PERSONAL_COLLECTION="$(_cfg_get "${file}" output collection_name)"
    PERSONAL_PHOTO_COUNT="$(_cfg_get "${file}" source expected_count)"
    if [[ ! "${PERSONAL_SITE_COMMIT}" =~ ^[0-9a-f]{40}$ ]]; then
        _personal_bad "config [personal] site_commit must be 40 lower" \
            "case hex digits"
        return 1
    fi
    if [[ ! "${PERSONAL_CONTENT_COMMIT}" =~ ^[0-9a-f]{40}$ ]]; then
        _personal_bad "config [personal] content_commit must be 40 lower" \
            "case hex digits"
        return 1
    fi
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

# Run git so a login request fails instead of prompting.
# Exits with git's status.
_personal_git() {
    GIT_TERMINAL_PROMPT=0 git "$@"
}

# Leave DIR as a clean checkout of COMMIT from URL, cloning if absent.
# Returns 0, or 1 naming what failed on stderr.
personal_checkout() {
    local dir="$1" url="$2" commit="$3" resolved top origin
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
    if ! _personal_git -C "${dir}" fetch -q origin; then
        echo "personal: fetch failed: ${url}" >&2
        return 1
    fi
    if ! _personal_git -C "${dir}" merge-base --is-ancestor \
        "${commit}" refs/remotes/origin/main 2>/dev/null; then
        echo "personal: commit is not on origin/main: ${commit}" >&2
        return 1
    fi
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
