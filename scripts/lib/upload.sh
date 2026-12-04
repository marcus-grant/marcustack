#!/usr/bin/env bash
# Upload the site tree to the two Bunny storage zones over HTTP.
# Zone listing gives per-file SHA256; unchanged files are skipped.
# Sources output.sh, next to it, for output_emit. Its lines never name
# a zone, a host or a storage URL.

# shellcheck source=scripts/lib/output.sh
source "${BASH_SOURCE[0]%/*}/output.sh"

# List one remote directory as "sha256  name" lines, files only.
# Args: hdr_file host zone path stall_seconds.
# Missing dirs list as 200 and empty.
# Exits 1 naming the path and status unless the API answers 200.
_bunny_ls() {
    local hdr="$1" host="$2" zone="$3" path="$4" stall="$5"
    local body code rc=0
    body="$(mktemp)"
    code="$(curl -s -o "${body}" -w '%{http_code}' \
        --speed-limit 1 --speed-time "${stall}" \
        --connect-timeout "${stall}" \
        --header @"${hdr}" \
        "https://${host}/${zone}/${path}/")" || rc=$?
    if [[ "${rc}" -ne 0 || "${code}" != "200" ]]; then
        output_emit upload failure \
            "listing failed (${code:-curl ${rc}}): ${path}"
        rm -f "${body}"
        return 1
    fi
    jq -r '.[] | select(.IsDirectory | not)
             | "\(.Checksum // "-")  \(.ObjectName)"' <"${body}" || rc=$?
    rm -f "${body}"
    if [[ "${rc}" -ne 0 ]]; then
        output_emit upload failure "listing unreadable: ${path}"
        return 1
    fi
}

# PUT one local file to the remote path.
# Args: hdr_file host zone remote_path local_file stall_seconds.
_bunny_put() {
    local hdr="$1" host="$2" zone="$3" rpath="$4" lfile="$5"
    local stall="$6" code
    code="$(curl -s -o /dev/null -w '%{http_code}' -X PUT \
        --speed-limit 1 --speed-time "${stall}" \
        --connect-timeout "${stall}" \
        --header @"${hdr}" --upload-file "${lfile}" \
        "https://${host}/${zone}/${rpath}")"
    if [[ "${code}" != "201" ]]; then
        output_emit upload failure "upload failed (${code}): ${rpath}"
        return 1
    fi
}

# DELETE one remote file.
# Args: hdr_file host zone remote_path stall_seconds.
_bunny_rm() {
    local hdr="$1" host="$2" zone="$3" rpath="$4" stall="$5" code
    code="$(curl -s -o /dev/null -w '%{http_code}' -X DELETE \
        --speed-limit 1 --speed-time "${stall}" \
        --connect-timeout "${stall}" \
        --header @"${hdr}" \
        "https://${host}/${zone}/${rpath}")"
    if [[ "${code}" != "200" ]]; then
        output_emit upload failure "delete failed (${code}): ${rpath}"
        return 1
    fi
}

# Plan one directory against its remote listing.
# Args: local_dir remote_listing_file skip_existing manifest_excluded.
# Emits "put NAME", "del NAME", or "skip NAME" per file decision.
# Pure: reads the filesystem and the listing, touches no network.
# Exits 0; without the explicit return, the delete loop's last test
# would leak its status.
upload_plan_dir() {
    local ldir="$1" listing="$2" skip_existing="$3" exclude="$4"
    local name lsum rsum
    declare -A remote local_names
    while read -r rsum name; do
        [[ -n "${name}" ]] && remote["${name}"]="${rsum}"
    done <"${listing}"
    for f in "${ldir}"/*; do
        [[ -f "${f}" || -L "${f}" ]] || continue
        name="$(basename "${f}")"
        local_names["${name}"]=1
        if [[ "${exclude}" == "1" && "${name}" == "manifest.json" ]]; then
            continue
        fi
        if [[ -z "${remote[${name}]:-}" ]]; then
            echo "put ${name}"
        elif [[ "${skip_existing}" == "1" ]]; then
            echo "skip ${name}"
        else
            lsum="$(sha256sum <"${f}" | cut -d' ' -f1)"
            rsum="$(tr '[:upper:]' '[:lower:]' \
                <<<"${remote[${name}]}")"
            if [[ "${lsum}" == "${rsum}" ]]; then
                echo "skip ${name}"
            else
                echo "put ${name}"
            fi
        fi
    done
    if [[ "${skip_existing}" != "1" ]]; then
        for name in "${!remote[@]}"; do
            [[ -z "${local_names[${name}]:-}" ]] &&
                echo "del ${name}"
        done
    fi
    return 0
}

# Execute a plan for one directory pair.
# Args: hdr host zone ldir rdir skip_existing exclude stall_seconds.
# Prints to stderr one plan line, then one line per transfer.
# Exits 1 at the first failed listing, planning, put, or delete.
_upload_dir() {
    local hdr="$1" host="$2" zone="$3" ldir="$4" rdir="$5"
    local skip="$6" exclude="$7" stall="$8"
    local listing plan action name rc=0 puts dels skips total i=0
    listing="$(mktemp)"
    plan="$(mktemp)"
    if ! _bunny_ls "${hdr}" "${host}" "${zone}" "${rdir}" \
        "${stall}" >"${listing}"; then
        rc=1
    elif ! upload_plan_dir "${ldir}" "${listing}" \
        "${skip}" "${exclude}" >"${plan}"; then
        output_emit upload failure "${rdir}: planning failed"
        rc=1
    else
        puts="$(grep -c '^put ' "${plan}" || true)"
        dels="$(grep -c '^del ' "${plan}" || true)"
        skips="$(grep -c '^skip ' "${plan}" || true)"
        total=$((puts + dels))
        output_emit upload info \
            "${rdir}: put ${puts}, del ${dels}, skip ${skips}"
        while read -r action name; do
            case "${action}" in
            put)
                i=$((i + 1))
                output_emit upload info \
                    "${rdir}: put ${i}/${total} ${name}"
                _bunny_put "${hdr}" "${host}" "${zone}" \
                    "${rdir}/${name}" "${ldir}/${name}" "${stall}" ||
                    {
                        rc=1
                        break
                    }
                ;;
            del)
                i=$((i + 1))
                output_emit upload info \
                    "${rdir}: del ${i}/${total} ${name}"
                _bunny_rm "${hdr}" "${host}" "${zone}" \
                    "${rdir}/${name}" "${stall}" ||
                    {
                        rc=1
                        break
                    }
                ;;
            esac
        done <"${plan}"
    fi
    rm -f "${listing}" "${plan}"
    return "${rc}"
}

# Upload the pics zone: originals and display renditions.
# Args: pics_hdr host pics_zone site_dir collection stall_seconds.
# The pics zone uploads over curl by design, until it moves to S3.
# The header file is passed to curl by path, never read here.
# Exits 1 naming an unreadable header file, or at the first failing
# directory; later directories are not attempted.
upload_pics() {
    local hdr="$1" host="$2" zone="$3" site="$4" collection="$5"
    local stall="$6"
    local pics="${site}/pics/${collection}"
    if [[ ! -r "${hdr}" ]]; then
        output_emit upload failure "header file not readable: ${hdr}"
        return 1
    fi
    local kind
    for kind in original display; do
        _upload_dir "${hdr}" "${host}" "${zone}" \
            "${pics}/${kind}" "pics/${collection}/${kind}" 1 1 "${stall}" ||
            return 1
    done
}

# Upload the site zone over curl: previews, thumbnails, gallery pages.
# Args: site_hdr host site_zone site_dir collection stall_seconds.
# Deprecated: curl is the site zone's fallback transport only.
# Gallery pages go to both the gallery/ and galleries/ prefixes.
# The header file is passed to curl by path, never read here.
# Exits 1 naming an unreadable header file, or at the first failing
# directory; later directories are not attempted.
upload_site_curl() {
    local hdr="$1" host="$2" zone="$3" site="$4" collection="$5"
    local stall="$6"
    local pics="${site}/pics/${collection}"
    if [[ ! -r "${hdr}" ]]; then
        output_emit upload failure "header file not readable: ${hdr}"
        return 1
    fi
    local kind
    for kind in preview thumb; do
        _upload_dir "${hdr}" "${host}" "${zone}" \
            "${pics}/${kind}" "pics/${collection}/${kind}" 0 0 "${stall}" ||
            return 1
    done
    local prefix
    for prefix in gallery galleries; do
        _upload_dir "${hdr}" "${host}" "${zone}" \
            "${site}/gallery/${collection}" "${prefix}/${collection}" \
            0 0 "${stall}" ||
            return 1
        _upload_dir "${hdr}" "${host}" "${zone}" \
            "${site}/gallery/${collection}/pic" \
            "${prefix}/${collection}/pic" 0 0 "${stall}" ||
            return 1
    done
}

# Remove a temp log file, then re-raise the signal that interrupted
# the sync with its default action.
# Args: log_file signal.
_rclone_signal_cleanup() {
    rm -f "$1"
    trap - INT TERM
    kill -s "$2" "${BASHPID}"
}

# Run rclone with the site zone name replaced in the output it logs.
# Args: site_zone subcommand rclone_args...
# The flags follow OUTPUT_MODE.
# Log renderer: -v --stats 0, all output through the zone filter to
# stderr.
# Terminal renderer: --progress, whose block goes to stderr
# unfiltered so it draws live. Everything else rclone logs, and its
# own stderr, goes to a 0600 temp file under /tmp, which is filtered
# to stderr after the sync and removed on every exit path, signals
# included. Without a temp file nothing could be kept off the screen,
# so a failing mktemp falls back to the log renderer's invocation.
# Exits with rclone's status, not the filter's.
_rclone_redacted() {
    local zone="$1" cmd="$2" logf=""
    shift 2
    if [[ "${OUTPUT_MODE}" == "terminal" ]]; then
        logf="$(mktemp /tmp/marcustack-rclone.XXXXXX 2>/dev/null)" ||
            logf=""
    fi
    if [[ -z "${logf}" ]]; then
        rclone "${cmd}" -v --stats 0 "$@" 2>&1 |
            sed "s|${zone}|<site-zone>|g" >&2
        return "${PIPESTATUS[0]}"
    fi
    local rc=0 saved
    saved="$(trap -p INT TERM)"
    trap '_rclone_signal_cleanup "${logf}" INT' INT
    trap '_rclone_signal_cleanup "${logf}" TERM' TERM
    # shellcheck disable=SC2094 # rclone logs to the file and its own
    # stderr is appended to the same file on purpose, to keep both
    # off the screen until the filter has run.
    rclone "${cmd}" --progress --log-file "${logf}" "$@" >&2 2>>"${logf}" ||
        rc=$?
    sed "s|${zone}|<site-zone>|g" <"${logf}" >&2
    rm -f "${logf}"
    trap - INT TERM
    [[ -z "${saved}" ]] || eval "${saved}"
    return "${rc}"
}

# Check rclone is installed, then that its config file is readable.
# Args: rclone_conf.
# The config file is tested by path, never read.
# Exits 1 naming rclone, or the unreadable config path.
_rclone_precheck() {
    local conf="$1"
    if ! command -v rclone >/dev/null 2>&1; then
        output_emit upload failure "rclone not found on PATH"
        return 1
    fi
    if [[ ! -r "${conf}" ]]; then
        output_emit upload failure "rclone config not readable: ${conf}"
        return 1
    fi
}

# Upload the site zone with rclone over Bunny's S3 API.
# Args: rclone_conf site_zone site_dir collection stall_seconds.
# One checksum sync per directory: previews, thumbnails, and the
# gallery pages to both the gallery/ and galleries/ prefixes.
# The rclone config file is passed by path, never read here.
# Exits 1 naming rclone when it is not installed, naming an
# unreadable rclone config file, or at the first failing sync;
# later syncs are not attempted.
upload_site_rclone() {
    local conf="$1" zone="$2" site="$3" collection="$4" stall="$5"
    _rclone_precheck "${conf}" || return 1
    local -a flags=(--checksum --config "${conf}"
        --contimeout "${stall}s" --timeout "${stall}s")
    local pics="${site}/pics/${collection}" kind prefix
    for kind in preview thumb; do
        _rclone_redacted "${zone}" sync "${flags[@]}" "${pics}/${kind}" \
            "site:${zone}/pics/${collection}/${kind}" ||
            return 1
    done
    for prefix in gallery galleries; do
        _rclone_redacted "${zone}" sync "${flags[@]}" \
            "${site}/gallery/${collection}" \
            "site:${zone}/${prefix}/${collection}" ||
            return 1
    done
}

# Upload split: originals and display to the pics zone over curl,
# site-owned dirs to the site zone over the chosen transport.
# Args: pics_hdr site_hdr host pics_zone site_zone site_dir
# collection stall_seconds transport rclone_conf rclone_stall_seconds.
# Transport is rclone or curl; anything else fails naming it.
# Every pre-check for the chosen transport runs before any upload:
# the pics header always, then the site header for curl, or rclone
# and its config for rclone.
# A transport never requires the other transport's credentials.
# The pics half runs first; the site half is not attempted when it
# fails.
# Header files and the rclone config are passed by path, never read.
# Exits 1 naming the failed pre-check, or when either half fails.
upload_site() {
    local pics_hdr="$1" site_hdr="$2" host="$3"
    local pics_zone="$4" site_zone="$5" site="$6" collection="$7"
    local stall="$8" transport="$9" conf="${10}" rstall="${11}"
    case "${transport}" in
    rclone) _rclone_precheck "${conf}" || return 1 ;;
    curl) ;;
    *)
        output_emit upload failure "unknown site transport: ${transport}"
        return 1
        ;;
    esac
    local -a hdrs=("${pics_hdr}")
    [[ "${transport}" == "curl" ]] && hdrs+=("${site_hdr}")
    local hdr
    for hdr in "${hdrs[@]}"; do
        if [[ ! -r "${hdr}" ]]; then
            output_emit upload failure "header file not readable: ${hdr}"
            return 1
        fi
    done
    upload_pics "${pics_hdr}" "${host}" "${pics_zone}" "${site}" \
        "${collection}" "${stall}" ||
        return 1
    if [[ "${transport}" == "rclone" ]]; then
        upload_site_rclone "${conf}" "${site_zone}" "${site}" \
            "${collection}" "${rstall}"
    else
        upload_site_curl "${site_hdr}" "${host}" "${site_zone}" "${site}" \
            "${collection}" "${stall}"
    fi
}
