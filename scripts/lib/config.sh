#!/usr/bin/env bash
# scripts/lib/config.sh
# Reads machine-local configuration. See doc/CONTRIBUTE.md for the
# rule that this file holds paths and counts only, never credentials.

# Read one key from a TOML table into stdout.
# Exits 0 always; absent keys produce empty output.
_cfg_get() {
    local file="$1" table="$2" key="$3"
    awk -v table="[${table}]" -v key="${key}" '
        $0 == table { in_table = 1; next }
        /^\[/ { in_table = 0 }
        in_table && $1 == key {
            sub(/^[^=]*=[[:space:]]*/, "")
            gsub(/^"|"$/, "")
            print
            exit
        }
    ' "${file}"
}

# Read one inline TOML array, possibly spanning lines, as one line.
# Comments are dropped, newlines become spaces, strings stay intact.
# Absent key: no output. A structural failure prints !REASON, where
# REASON is notarray, unclosed-eof, unclosed-table, or trailing.
# Exits 0 always.
_cfg_array_raw() {
    local file="$1" table="$2" key="$3"
    awk -v table="[${table}]" -v key="${key}" '
        function scan(s,    i, c, post) {
            instr = 0
            for (i = 1; i <= length(s); i++) {
                c = substr(s, i, 1)
                if (instr) {
                    out = out c
                    if (c == "\\") { i++; out = out substr(s, i, 1) }
                    else if (c == "\"") instr = 0
                } else if (c == "\"") {
                    instr = 1
                    out = out c
                } else if (c == "#") {
                    return
                } else if (c == "]") {
                    out = out c
                    closed = 1
                    post = substr(s, i + 1)
                    sub(/#.*$/, "", post)
                    gsub(/[ \t\r]/, "", post)
                    if (post != "") status = "trailing"
                    return
                } else {
                    out = out c
                }
            }
        }
        collecting {
            if ($0 ~ /^[ \t]*\[/) { status = "unclosed-table"; exit }
            out = out " "
            scan($0)
            if (closed || status != "") exit
            next
        }
        $0 == table { in_table = 1; next }
        /^\[/ { in_table = 0 }
        in_table && $0 ~ ("^[ \t]*" key "[ \t]*=") {
            found = 1
            v = $0
            sub(/^[^=]*=[ \t]*/, "", v)
            if (substr(v, 1, 1) != "[") { status = "notarray"; exit }
            out = "["
            scan(substr(v, 2))
            if (closed || status != "") exit
            collecting = 1
            next
        }
        END {
            if (!found) exit
            if (status != "") print "!" status
            else if (!closed) print "!unclosed-eof"
            else print out
        }
    ' "${file}"
}

# Read an inline TOML array of strings, one entry per line.
# The array may span lines and carry comments.
# Absent key: no output, exits 0.
# Malformed or empty array: names the key on stderr, never a value,
# and exits 1.
_cfg_array_get() {
    local file="$1" table="$2" key="$3"
    local raw inner token n=0 why
    local -a tokens=()

    raw="$(_cfg_array_raw "${file}" "${table}" "${key}")"
    [[ -z "${raw}" ]] && return 0

    if [[ "${raw}" == "!"* ]]; then
        case "${raw#!}" in
        notarray) why="must be an array" ;;
        unclosed-eof) why="array is not closed before end of file" ;;
        unclosed-table) why="array is not closed before the next table" ;;
        *) why="has content after the closing bracket" ;;
        esac
        echo "config ${file}: ${key} ${why}" >&2
        return 1
    fi

    inner="${raw#\[}"
    inner="${inner%\]}"
    inner="${inner#"${inner%%[![:space:]]*}"}"
    inner="${inner%"${inner##*[![:space:]]}"}"
    if [[ -z "${inner}" ]]; then
        echo "config ${file}: ${key} must not be empty" >&2
        return 1
    fi

    IFS=, read -ra tokens <<<"${inner}"
    for token in "${tokens[@]}"; do
        n=$((n + 1))
        token="${token#"${token%%[![:space:]]*}"}"
        token="${token%"${token##*[![:space:]]}"}"
        if [[ ! "${token}" =~ ^\"[^\"]+\"$ ]]; then
            echo "config ${file}: ${key} entry ${n} is not a quoted" \
                "string" >&2
            return 1
        fi
        token="${token#\"}"
        printf '%s\n' "${token%\"}"
    done
}

# Resolve a path against the repository root when relative.
# Absolute paths pass through unchanged.
_cfg_abs() {
    local path="$1"
    [[ -z "${path}" ]] && return 0
    [[ "${path}" == /* ]] && {
        printf '%s' "${path}"
        return 0
    }
    printf '%s/%s' "$(git rev-parse --show-toplevel)" "${path}"
}

# Load configuration into CFG_* variables.
# Exits non-zero with a message naming what was not found.
load_config() {
    local file="$1"
    local key value missing=()

    if [[ ! -f "${file}" ]]; then
        echo "config file not found: ${file}" >&2
        return 1
    fi

    export CFG_FULL_DIR CFG_WEB_DIR CFG_EXPECTED_COUNT
    export CFG_SITE_DIR CFG_COLLECTION_NAME CFG_GALLERIA_VERSION
    export CFG_STORAGE_HOST CFG_PICS_ZONE CFG_SITE_ZONE
    export CFG_PICS_HDR CFG_SITE_HDR CFG_STALL_SECONDS CFG_SITE_TRANSPORT
    export CFG_RCLONE_CONF
    export CFG_RCLONE_STALL_SECONDS
    export CFG_GALLERY_URLS
    export CFG_EDGE_ASSET_MIN_AGE CFG_EDGE_TIMEOUT_SECONDS

    CFG_FULL_DIR="$(_cfg_abs "$(_cfg_get "${file}" source full_dir)")"
    CFG_WEB_DIR="$(_cfg_abs "$(_cfg_get "${file}" source web_dir)")"
    CFG_EXPECTED_COUNT="$(_cfg_get "${file}" source expected_count)"
    CFG_SITE_DIR="$(_cfg_abs "$(_cfg_get "${file}" output site_dir)")"
    CFG_GALLERIA_VERSION="$(_cfg_get "${file}" galleria version)"
    CFG_STORAGE_HOST="$(_cfg_get "${file}" deploy storage_host)"
    CFG_PICS_ZONE="$(_cfg_get "${file}" deploy pics_zone)"
    CFG_SITE_ZONE="$(_cfg_get "${file}" deploy site_zone)"
    CFG_COLLECTION_NAME="$(_cfg_get "${file}" output collection_name)"
    CFG_STALL_SECONDS="$(_cfg_get "${file}" deploy stall_seconds)"
    : "${CFG_STALL_SECONDS:=60}"
    CFG_RCLONE_STALL_SECONDS="$(_cfg_get "${file}" deploy rclone_stall_seconds)"
    : "${CFG_RCLONE_STALL_SECONDS:=10}"
    CFG_EDGE_ASSET_MIN_AGE="$(_cfg_get "${file}" deploy edge_asset_min_age)"
    : "${CFG_EDGE_ASSET_MIN_AGE:=86400}"
    CFG_EDGE_TIMEOUT_SECONDS="$(_cfg_get "${file}" deploy \
        edge_timeout_seconds)"
    : "${CFG_EDGE_TIMEOUT_SECONDS:=15}"
    CFG_SITE_TRANSPORT="$(_cfg_get "${file}" deploy site_transport)"
    : "${CFG_SITE_TRANSPORT:=rclone}"
    local _hdr_dir
    _hdr_dir="${XDG_CONFIG_HOME:-${HOME}/.config}/marcustack/gallery"
    CFG_PICS_HDR="${_hdr_dir}/pics.hdr"
    CFG_SITE_HDR="${_hdr_dir}/site.hdr"
    CFG_RCLONE_CONF="${_hdr_dir}/rclone.conf"

    for key in full_dir web_dir expected_count \
        site_dir collection_name galleria_version \
        storage_host pics_zone site_zone; do
        value="CFG_${key^^}"
        [[ -z "${!value}" ]] && missing+=("${key}")
    done

    if [[ ${#missing[@]} -gt 0 ]]; then
        echo "config ${file} missing keys: ${missing[*]}" >&2
        return 1
    fi

    if [[ ! "${CFG_STALL_SECONDS}" =~ ^[1-9][0-9]*$ ]]; then
        echo "config ${file}: stall_seconds must be a positive integer" >&2
        return 1
    fi

    if [[ ! "${CFG_RCLONE_STALL_SECONDS}" =~ ^[1-9][0-9]*$ ]]; then
        echo "config ${file}: rclone_stall_seconds must be a positive" \
            "integer" >&2
        return 1
    fi

    if [[ ! "${CFG_EDGE_ASSET_MIN_AGE}" =~ ^[1-9][0-9]*$ ]]; then
        echo "config ${file}: edge_asset_min_age must be a positive" \
            "integer" >&2
        return 1
    fi

    if [[ ! "${CFG_EDGE_TIMEOUT_SECONDS}" =~ ^[1-9][0-9]*$ ]]; then
        echo "config ${file}: edge_timeout_seconds must be a positive" \
            "integer" >&2
        return 1
    fi

    if [[ "${CFG_SITE_TRANSPORT}" != "rclone" &&
        "${CFG_SITE_TRANSPORT}" != "curl" ]]; then
        echo "config ${file}: site_transport must be rclone or curl" >&2
        return 1
    fi

    local urls n=0 url
    CFG_GALLERY_URLS=""
    urls="$(_cfg_array_get "${file}" deploy gallery_urls)" || return 1
    while IFS= read -r url; do
        [[ -z "${url}" ]] && continue
        n=$((n + 1))
        if [[ ! "${url}" =~ ^https://.+/$ ]]; then
            echo "config ${file}: gallery_urls entry ${n} must start" \
                "with https:// and end with /" >&2
            return 1
        fi
    done <<<"${urls}"
    CFG_GALLERY_URLS="${urls}"

    for key in CFG_FULL_DIR CFG_WEB_DIR; do
        [[ -d "${!key}" ]] && continue
        echo "source directory not found: ${!key}" >&2
        return 1
    done
}
