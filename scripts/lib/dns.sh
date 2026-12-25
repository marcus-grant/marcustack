#!/usr/bin/env bash
# scripts/lib/dns.sh
# Read-only check that a nameserver serves every expected DNS record.
# Records come from a JSON file that OpenTofu reads too. Output names
# each record by its label and type only, never a name, a value, the
# zone, the nameserver, or any output from dig.
#
# Author: Marcus Grant
# Created: 2026-12-25
# License: AGPL-3.0-or-later

# jq program printing four fields per record, each ended by a NUL:
# label, type, full name, and the expected answer in the normalised
# form _dns_norm_answer gives a dig answer line.
# shellcheck disable=SC2016 # $z, $l and $r are jq variables.
_DNS_JQ_RECORDS='
def low: ascii_downcase;
def nodot: low | rtrimstr(".");
.zone as $z | .records | to_entries[] | .key as $l | .value as $r
| (if $r.name == "" then $z else "\($r.name).\($z)" end) as $full
| (if $r.type == "MX" then "\($r.priority) \($r.value | nodot)"
   elif $r.type == "CAA"
   then "\($r.flags) \($r.tag | low) \($r.value | low)"
   elif $r.type == "CNAME" then $r.value | nodot
   elif $r.type == "TXT" then $r.value
   elif $r.type == "PullZone" then ""
   else $r.value | low end) as $want
| [$l, $r.type, $full, $want] | map(. + "\u0000") | add
'

# jq program printing one line per problem in a record file, nothing
# when it is fit to check. A line names a record by its label only,
# and never names a label that is not plain.
# shellcheck disable=SC2016 # $l and $r are jq variables.
_DNS_JQ_PROBLEMS='
def str: type == "string";
def count: type == "number" and . >= 0 and . == floor;
def dname: str and test("^[A-Za-z0-9_*][A-Za-z0-9_.*-]*$");
def field($r; $f; ok): if $r[$f] | ok then empty
    else "missing or invalid field \($f)" end;
def problems($r):
    if ($r | type) != "object" then "not an object"
    else field($r; "name"; str), field($r; "type"; str),
        (if $r.type == "PullZone" then empty
         else field($r; "value"; str) end),
        (if ($r.type | str) and ($r.type
            | IN("A", "AAAA", "CNAME", "MX", "TXT", "CAA", "PullZone")
            | not)
         then "unsupported type" else empty end),
        (if $r.type == "MX" then field($r; "priority"; count)
         else empty end),
        (if $r.type == "CAA"
         then field($r; "flags"; count), field($r; "tag"; str)
         else empty end),
        (if ($r.name | str) and $r.name != "" and ($r.name | dname | not)
         then "invalid name" else empty end)
    end;
if type != "object" then "record file is not a JSON object"
elif (.zone | str | not) or .zone == "" then "zone is missing or empty"
elif (.zone | dname | not) then "zone is not a valid domain name"
elif (.records | type) != "object" or (.records | length) == 0
then "no records"
else .records | to_entries[] | .key as $l | .value as $r
    | if ($l | test("^[A-Za-z0-9_-]+$") | not)
      then "a record label has characters outside A-Z a-z 0-9 _ -"
      else problems($r) | "record \($l): \(.)" end
end
'

# Print one input problem on stderr.
_dns_bad() {
    printf 'dns check: %s\n' "$1" >&2
}

# Check the nameserver, the tools and the record file before any
# lookup. Prints each problem found. Exits 1 if there was one.
# Args: record_file nameserver.
_dns_validate() {
    local file="$1" ns="$2" tool problems
    if [[ -z "${ns}" ]]; then
        _dns_bad "nameserver is required"
        return 1
    fi
    if [[ ! "${ns}" =~ ^[A-Za-z0-9.:-]+$ ]]; then
        _dns_bad "nameserver has characters outside A-Z a-z 0-9 . : -"
        return 1
    fi
    for tool in jq dig; do
        if ! command -v "${tool}" >/dev/null 2>&1; then
            _dns_bad "${tool} not found"
            return 1
        fi
    done
    if [[ ! -f "${file}" || ! -r "${file}" ]]; then
        _dns_bad "record file not found or unreadable: ${file}"
        return 1
    fi
    if ! jq -se 'length == 1' "${file}" >/dev/null 2>&1; then
        _dns_bad "record file is empty or not valid JSON: ${file}"
        return 1
    fi
    problems="$(jq -r "${_DNS_JQ_PROBLEMS}" "${file}")"
    if [[ -n "${problems}" ]]; then
        while IFS= read -r tool; do
            _dns_bad "${tool}"
        done <<<"${problems}"
        return 1
    fi
}

# Print one passing check line.
# Args: label type.
_dns_ok() {
    printf 'ok   %s %s\n' "$1" "$2"
}

# Print one failing check line.
# Args: label type reason.
_dns_fail() {
    printf 'FAIL %s %s: %s\n' "$1" "$2" "$3"
}

# Print the text of a dig quoted answer: every double-quoted piece
# joined with nothing between, each backslash escape undone.
# Text outside the quotes is dropped.
_dns_txt() {
    local s="$1" out="" c i=0 inq=0
    while [[ "${i}" -lt "${#s}" ]]; do
        c="${s:i:1}"
        if [[ "${inq}" -eq 1 && "${c}" == "\\" ]]; then
            out+="${s:i+1:1}"
            i=$((i + 2))
            continue
        fi
        if [[ "${c}" == '"' ]]; then
            inq=$((1 - inq))
        elif [[ "${inq}" -eq 1 ]]; then
            out+="${c}"
        fi
        i=$((i + 1))
    done
    printf '%s' "${out}"
}

# Print one dig answer line in the form the expected answers use:
# lower case but for TXT, no trailing dot on a CNAME or MX target.
# Args: type line.
_dns_norm_answer() {
    local type="$1" line="$2" a b rest
    case "${type}" in
    TXT) _dns_txt "${line}" ;;
    CAA)
        read -r a b rest <<<"${line}"
        rest="$(_dns_txt "${rest}")"
        printf '%s %s %s' "${a}" "${b,,}" "${rest,,}"
        ;;
    MX)
        read -r a b <<<"${line,,}"
        printf '%s %s' "${a}" "${b%.}"
        ;;
    CNAME)
        line="${line,,}"
        printf '%s' "${line%.}"
        ;;
    *) printf '%s' "${line,,}" ;;
    esac
}

# Exit 0 when ITEM is one of the newline-ended entries of LIST.
# Args: list item.
_dns_has() {
    local entry
    while IFS= read -r entry; do
        [[ "${entry}" == "$2" ]] && return 0
    done < <(printf '%s' "$1")
    return 1
}

# Print how many entries of GOT are not entries of WANT.
# Args: got want.
_dns_extra() {
    local entry n=0
    while IFS= read -r entry; do
        _dns_has "$2" "${entry}" || n=$((n + 1))
    done < <(printf '%s' "$1")
    printf '%s' "${n}"
}

# Print why one record failed, or nothing when it passed.
# Args: answers want_all want_one.
_dns_reason() {
    local got="$1" all="$2" one="$3" extra
    local -a why=()
    if [[ -z "${got}" ]]; then
        printf 'no answer'
        return 0
    fi
    _dns_has "${got}" "${one}" || why+=("no matching answer")
    extra="$(_dns_extra "${got}" "${all}")"
    if [[ "${extra}" -eq 1 ]]; then
        why+=("1 unexpected answer")
    elif [[ "${extra}" -gt 1 ]]; then
        why+=("${extra} unexpected answers")
    fi
    [[ "${#why[@]}" -eq 0 ]] && return 0
    printf '%s' "${why[0]}"
    [[ "${#why[@]}" -eq 1 ]] || printf ', %s' "${why[1]}"
}

# Look up one name and type. Sets DNS_ANSWERS to the normalised
# answers, each ended by a newline. Exits with dig's status.
# Bunny answers a PullZone record with addresses, so that asks for A.
# dig's output is never printed: its errors name the host.
# Args: nameserver full_name type.
_dns_lookup() {
    local ns="$1" full="$2" type="$3" out line rc=0
    DNS_ANSWERS=""
    [[ "${type}" != "PullZone" ]] || type="A"
    out="$(dig -r +short +time=5 +tries=2 "@${ns}" "${full}" "${type}" \
        2>/dev/null)" || rc=$?
    [[ "${rc}" -eq 0 ]] || return "${rc}"
    while IFS= read -r line; do
        [[ -z "${line}" || "${line}" == ";"* ]] && continue
        DNS_ANSWERS+="$(_dns_norm_answer "${type}" "${line}")"$'\n'
    done <<<"${out}"
}

# Check every record in a record file against one nameserver, with one
# lookup per distinct name and type. Runs every check.
# Exits 1 if any failed, or before any lookup if the input is bad.
# Args: record_file nameserver.
dns_check() {
    local file="${1:-}" ns="${2:-}"
    local i key label type full lrc reason rc=0
    local -a f=()
    local -A got=() lrcs=() want=()

    _dns_validate "${file}" "${ns}" || return 1
    mapfile -d '' -t f < <(jq -j "${_DNS_JQ_RECORDS}" "${file}")
    for ((i = 0; i < ${#f[@]}; i += 4)); do
        key="${f[i + 1]} ${f[i + 2],,}"
        want["${key}"]+="${f[i + 3]}"$'\n'
    done
    for ((i = 0; i < ${#f[@]}; i += 4)); do
        label="${f[i]}" type="${f[i + 1]}" full="${f[i + 2]}"
        key="${type} ${full,,}"
        if [[ -z "${lrcs[${key}]+set}" ]]; then
            lrc=0
            _dns_lookup "${ns}" "${full}" "${type}" || lrc=$?
            lrcs["${key}"]="${lrc}"
            got["${key}"]="${DNS_ANSWERS}"
        fi
        if [[ "${lrcs[${key}]}" -ne 0 ]]; then
            reason="lookup failed (dig exit ${lrcs[${key}]})"
        elif [[ "${type}" == "PullZone" && -n "${got[${key}]}" ]]; then
            # Bunny picks the addresses, so any answer will do.
            reason=""
        else
            reason="$(_dns_reason "${got[${key}]}" "${want[${key}]}" \
                "${f[i + 3]}")"
        fi
        if [[ -z "${reason}" ]]; then
            _dns_ok "${label}" "${type}"
        else
            _dns_fail "${label}" "${type}" "${reason}"
            rc=1
        fi
    done
    return "${rc}"
}
