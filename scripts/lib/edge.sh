#!/usr/bin/env bash
# scripts/lib/edge.sh
# Read-only check that the edge revalidates HTML and caches immutable
# assets. GET only, no credentials, no network call but the targets.
# Output names each URL by its path below the host, tagged with the
# entry label, and never prints the host or curl's own stderr.
#
# Author: Marcus Grant
# Created: 2026-12-02
# License: AGPL-3.0-or-later

# Print the path below the host for an https URL, with leading slash.
_edge_path() {
    local rest="${1#https://}"
    printf '/%s' "${rest#*/}"
}

# Print one passing check line.
# Args: label path message.
_edge_ok() {
    printf 'ok   %s %s: %s\n' "$1" "$2" "$3"
}

# Print one failing check line.
# Args: label path message.
_edge_fail() {
    printf 'FAIL %s %s: %s\n' "$1" "$2" "$3"
}

# GET one URL, headers to a file and body to a file.
# Sets EDGE_CODE to the HTTP status. Exits with curl's status.
# curl's stderr is discarded because its errors name the host.
# Args: url timeout header_file body_file [extra curl args].
_edge_get() {
    local url="$1" timeout="$2" hdr="$3" body="$4" rc=0
    shift 4
    EDGE_CODE="$(curl -s -D "${hdr}" -o "${body}" -w '%{http_code}' \
        --connect-timeout "${timeout}" --max-time "${timeout}" \
        "$@" "${url}" 2>/dev/null)" || rc=$?
    return "${rc}"
}

# Print a response header's value from the last response in a file.
# Repeated headers join with a comma. Names match case-insensitively.
# Args: header_file name.
_edge_header() {
    tr -d '\r' <"$1" | awk -v name="${2,,}" '
        /^HTTP\// { val = ""; next }
        {
            i = index($0, ":")
            if (i && tolower(substr($0, 1, i - 1)) == name) {
                v = substr($0, i + 1)
                sub(/^[ \t]+/, "", v)
                val = (val == "" ? v : val ", " v)
            }
        }
        END { print val }
    '
}

# Exit 0 when a Cache-Control value forces revalidation:
# a no-cache token or max-age of exactly 0.
_edge_forces_revalidation() {
    local cc="${1,,}" token
    local -a tokens=()
    IFS=, read -ra tokens <<<"${cc}"
    for token in "${tokens[@]}"; do
        token="${token//[[:space:]]/}"
        [[ "${token}" == "no-cache" || "${token}" == "max-age=0" ]] &&
            return 0
    done
    return 1
}

# Print the max-age seconds of a Cache-Control value, nothing if none.
# Matches max-age as its own token, never inside s-maxage.
_edge_max_age() {
    local cc="${1,,}" token
    local -a tokens=()
    IFS=, read -ra tokens <<<"${cc}"
    for token in "${tokens[@]}"; do
        token="${token//[[:space:]]/}"
        if [[ "${token}" =~ ^max-age=([0-9]+)$ ]]; then
            printf '%s' "${BASH_REMATCH[1]}"
            return 0
        fi
    done
}

# Check one page: 200, forced revalidation, a validator, and a 304 or a
# full 200 on a repeat request carrying that validator.
# Exits 1 after printing each failure.
# Args: label url timeout tmpdir.
_edge_check_page() {
    local label="$1" url="$2" timeout="$3" tmp="$4"
    local path rc=0 cc etag lm bad=0
    local -a cond=()
    path="$(_edge_path "${url}")"

    _edge_get "${url}" "${timeout}" "${tmp}/h" "${tmp}/b" || rc=$?
    if [[ "${rc}" -ne 0 ]]; then
        _edge_fail "${label}" "${path}" "request failed (curl exit ${rc})"
        return 1
    fi
    if [[ "${EDGE_CODE}" != "200" ]]; then
        _edge_fail "${label}" "${path}" "status ${EDGE_CODE}, want 200"
        return 1
    fi

    cc="$(_edge_header "${tmp}/h" cache-control)"
    if ! _edge_forces_revalidation "${cc}"; then
        _edge_fail "${label}" "${path}" \
            "cache-control does not force revalidation"
        bad=1
    fi

    etag="$(_edge_header "${tmp}/h" etag)"
    lm="$(_edge_header "${tmp}/h" last-modified)"
    if [[ -n "${etag}" ]]; then
        cond=(-H "If-None-Match: ${etag}")
    elif [[ -n "${lm}" ]]; then
        cond=(-H "If-Modified-Since: ${lm}")
    else
        _edge_fail "${label}" "${path}" "no ETag or Last-Modified"
        return 1
    fi

    rc=0
    _edge_get "${url}" "${timeout}" "${tmp}/h2" "${tmp}/b2" \
        "${cond[@]}" || rc=$?
    if [[ "${rc}" -ne 0 ]]; then
        _edge_fail "${label}" "${path}" \
            "repeat request failed (curl exit ${rc})"
        return 1
    fi
    if [[ "${EDGE_CODE}" != "304" && "${EDGE_CODE}" != "200" ]]; then
        _edge_fail "${label}" "${path}" \
            "repeat request status ${EDGE_CODE}, want 304 or 200"
        bad=1
    fi

    [[ "${bad}" -eq 0 ]] || return 1
    _edge_ok "${label}" "${path}" "revalidates, ${EDGE_CODE} on repeat"
}

# Check one asset: 200 and a max-age of at least the minimum.
# Exits 1 after printing the failure.
# Args: label url min_age timeout tmpdir.
_edge_check_asset() {
    local label="$1" url="$2" min_age="$3" timeout="$4" tmp="$5"
    local path rc=0 age
    path="$(_edge_path "${url}")"

    _edge_get "${url}" "${timeout}" "${tmp}/h" "${tmp}/b" || rc=$?
    if [[ "${rc}" -ne 0 ]]; then
        _edge_fail "${label}" "${path}" "request failed (curl exit ${rc})"
        return 1
    fi
    if [[ "${EDGE_CODE}" != "200" ]]; then
        _edge_fail "${label}" "${path}" "status ${EDGE_CODE}, want 200"
        return 1
    fi

    age="$(_edge_max_age "$(_edge_header "${tmp}/h" cache-control)")"
    if [[ -z "${age}" ]]; then
        _edge_fail "${label}" "${path}" "no max-age"
        return 1
    fi
    if [[ "${age}" -lt "${min_age}" ]]; then
        _edge_fail "${label}" "${path}" \
            "max-age ${age} below minimum ${min_age}"
        return 1
    fi
    _edge_ok "${label}" "${path}" "max-age ${age}"
}

# Generic core: check pages and assets under one base URL.
# Runs every check. Exits 1 if any failed.
# Page and asset paths are relative to the base.
# Args: label base min_age timeout -- page... -- asset...
edge_check_site() {
    local label="$1" base="$2" min_age="$3" timeout="$4"
    local arg seps=0 tmp rc=0
    local -a pages=() assets=()
    shift 4
    for arg in "$@"; do
        if [[ "${arg}" == "--" ]]; then
            seps=$((seps + 1))
        elif [[ "${seps}" -eq 1 ]]; then
            pages+=("${arg}")
        elif [[ "${seps}" -ge 2 ]]; then
            assets+=("${arg}")
        fi
    done

    tmp="$(mktemp -d)"
    for arg in "${pages[@]}"; do
        _edge_check_page "${label}" "${base}${arg}" "${timeout}" \
            "${tmp}" || rc=1
    done
    for arg in "${assets[@]}"; do
        _edge_check_asset "${label}" "${base}${arg}" "${min_age}" \
            "${timeout}" "${tmp}" || rc=1
    done
    rm -rf "${tmp}"
    return "${rc}"
}

# Print the grid index name that page1 names, from its body.
# Exits 1 when the request fails, the page is not 200, the attribute is
# missing, or the name is not a plain file name.
# Args: page1_url timeout.
_edge_discover_grid() {
    local tmp name rc=0
    tmp="$(mktemp -d)"
    _edge_get "$1" "$2" "${tmp}/h" "${tmp}/b" || rc=$?
    if [[ "${rc}" -eq 0 && "${EDGE_CODE}" == "200" ]]; then
        name="$(grep -o 'data-grid-index="[^"]*"' "${tmp}/b" |
            head -n1 | cut -d'"' -f2)" || name=""
    else
        name=""
    fi
    rm -rf "${tmp}"
    [[ "${name}" =~ ^[A-Za-z0-9._-]+$ ]] || return 1
    printf '%s' "${name}"
}

# Gallery layer: check every CFG_GALLERY_URLS entry.
# Pages are COLLECTION/ and COLLECTION/page1.html; the asset is the
# grid index page1 names, discovered because its name changes per build.
# Reads CFG_GALLERY_URLS, CFG_COLLECTION_NAME, CFG_EDGE_ASSET_MIN_AGE
# and CFG_EDGE_TIMEOUT_SECONDS. Exits 1 if any check failed.
edge_check_gallery() {
    local coll="${CFG_COLLECTION_NAME}" timeout="${CFG_EDGE_TIMEOUT_SECONDS}"
    local base label grid n=0 rc=0
    local -a urls=() assets=()

    if ! command -v curl >/dev/null 2>&1; then
        echo "edge check: curl not found" >&2
        return 1
    fi
    if [[ -z "${CFG_GALLERY_URLS}" ]]; then
        echo "edge check: gallery_urls is not set in config" >&2
        return 1
    fi

    mapfile -t urls <<<"${CFG_GALLERY_URLS}"
    for base in "${urls[@]}"; do
        [[ -z "${base}" ]] && continue
        n=$((n + 1))
        label="[${n}]"
        assets=()
        if grid="$(_edge_discover_grid "${base}${coll}/page1.html" \
            "${timeout}")"; then
            assets=("${coll}/${grid}")
        else
            _edge_fail "${label}" \
                "$(_edge_path "${base}${coll}/page1.html")" \
                "grid index not found"
            rc=1
        fi
        edge_check_site "${label}" "${base}" "${CFG_EDGE_ASSET_MIN_AGE}" \
            "${timeout}" -- "${coll}/" "${coll}/page1.html" \
            -- "${assets[@]}" || rc=1
    done
    return "${rc}"
}

# Print the name of the first stylesheet under /css/ that a page links.
# Exits 1 when the request fails, the page is not 200, no link is found,
# or the name is not a plain file name. A leading dot is refused too,
# since ".." would leave the folder.
# Args: page_url timeout.
_edge_discover_stylesheet() {
    local tmp name rc=0
    tmp="$(mktemp -d)"
    _edge_get "$1" "$2" "${tmp}/h" "${tmp}/b" || rc=$?
    if [[ "${rc}" -eq 0 && "${EDGE_CODE}" == "200" ]]; then
        name="$(grep -o 'href="/css/[^"]*"' "${tmp}/b" |
            head -n1 | cut -d'"' -f2)" || name=""
    else
        name=""
    fi
    rm -rf "${tmp}"
    name="${name#/css/}"
    [[ "${name}" =~ ^[A-Za-z0-9_-][A-Za-z0-9._-]*$ ]] || return 1
    printf '%s' "${name}"
}

# Personal layer: check personal-site under BASE, which ends with a
# slash. Pages are the front page and the gallery list, with and without
# its final slash; the asset is the first stylesheet the front page
# links, discovered because its name changes with its content.
# Exits 1 if any check failed or no stylesheet was found.
# Args: base min_age timeout.
edge_check_personal() {
    local base="$1" min_age="$2" timeout="$3"
    local label="[personal]" sheet rc=0
    local -a assets=()
    if sheet="$(_edge_discover_stylesheet "${base}" "${timeout}")"; then
        assets=("css/${sheet}")
    else
        _edge_fail "${label}" "$(_edge_path "${base}")" \
            "stylesheet not found"
        rc=1
    fi
    edge_check_site "${label}" "${base}" "${min_age}" "${timeout}" \
        -- "" gallery/ gallery -- "${assets[@]}" || rc=1
    return "${rc}"
}
