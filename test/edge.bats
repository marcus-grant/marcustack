#!/usr/bin/env bats
# Tests for the edge revalidation check. A stub curl first on PATH
# serves canned headers by URL, so no network and no live config are
# involved.
#
# Author: Marcus Grant
# Created: 2026-12-02
# License: AGPL-3.0-or-later

HOST1="leak.example.b-cdn.net"
HOST2="leak2.example.b-cdn.net"
PAGE_DIR="/gallery/test-wedding"
GRID="grid-index-ABC123.json"

setup() {
    TEST_TMP="$(mktemp -d)"
    export TEST_TMP
    STUB_DIR="${TEST_TMP}/stub"
    export STUB_DIR
    mkdir -p "${STUB_DIR}" "${TEST_TMP}/bin"
    cat >"${TEST_TMP}/bin/curl" <<'STUB'
#!/usr/bin/env bash
dfile="" ofile="" wfmt="" cond=0 url=""
printf '%s\n' "$*" >>"${STUB_DIR}/calls"
while [[ $# -gt 0 ]]; do
    case "$1" in
    -D) dfile="$2"; shift 2 ;;
    -o) ofile="$2"; shift 2 ;;
    -w) wfmt="$2"; shift 2 ;;
    -H)
        case "${2,,}" in
        if-none-match:* | if-modified-since:*) cond=1 ;;
        esac
        shift 2
        ;;
    --connect-timeout | --max-time) shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
    esac
done
key="${url#https://}"
key="${key//\//_}"
rcfile="${STUB_DIR}/${key}.rc"
[[ "${cond}" -eq 1 && -f "${STUB_DIR}/${key}.rc-cond" ]] &&
    rcfile="${STUB_DIR}/${key}.rc-cond"
if [[ -f "${rcfile}" ]]; then
    [[ -f "${STUB_DIR}/${key}.err" ]] && cat "${STUB_DIR}/${key}.err" >&2
    exit "$(cat "${rcfile}")"
fi
hdrs=$'HTTP/1.1 404 Not Found\r\n\r\n'
if [[ "${cond}" -eq 1 ]]; then
    hdrs=$'HTTP/1.1 304 Not Modified\r\n\r\n'
    [[ -f "${STUB_DIR}/${key}.cond" ]] && hdrs="$(cat "${STUB_DIR}/${key}.cond")"$'\n'
elif [[ -f "${STUB_DIR}/${key}.hdr" ]]; then
    hdrs="$(cat "${STUB_DIR}/${key}.hdr")"$'\n'
fi
[[ -n "${dfile}" ]] && printf '%s' "${hdrs}" >"${dfile}"
if [[ -n "${ofile}" ]]; then
    if [[ "${cond}" -eq 0 && -f "${STUB_DIR}/${key}.body" ]]; then
        cat "${STUB_DIR}/${key}.body" >"${ofile}"
    else
        : >"${ofile}"
    fi
fi
code="$(printf '%s' "${hdrs}" | head -n1 | cut -d' ' -f2)"
[[ "${wfmt}" == *"http_code"* ]] && printf '%s' "${code}"
exit 0
STUB
    chmod +x "${TEST_TMP}/bin/curl"
    PATH="${TEST_TMP}/bin:${PATH}"
    source scripts/lib/edge.sh

    CFG_GALLERY_URLS="https://${HOST1}/gallery/"
    CFG_COLLECTION_NAME="test-wedding"
    CFG_EDGE_ASSET_MIN_AGE=86400
    CFG_EDGE_TIMEOUT_SECONDS=15
    serve_good_gallery "${HOST1}"
}

teardown() {
    rm -rf "${TEST_TMP}"
}

stub_key() {
    local key="${1#https://}"
    printf '%s' "${key//\//_}"
}

# Serve URL with a status line and header lines, CRLF terminated.
serve() {
    local url="$1" status="$2" h
    shift 2
    {
        printf 'HTTP/1.1 %s\r\n' "${status}"
        for h in "$@"; do printf '%s\r\n' "${h}"; done
        printf '\r\n'
    } >"${STUB_DIR}/$(stub_key "${url}").hdr"
}

# Serve the conditional (repeat) response for URL.
serve_cond() {
    local url="$1" status="$2"
    printf 'HTTP/1.1 %s\r\n\r\n' "${status}" \
        >"${STUB_DIR}/$(stub_key "${url}").cond"
}

# Make curl exit RC only for the conditional (repeat) request to URL.
serve_rc_cond() {
    printf '%s\n' "$2" >"${STUB_DIR}/$(stub_key "$1").rc-cond"
    printf '%s\n' "$3" >"${STUB_DIR}/$(stub_key "$1").err"
}

serve_body() {
    printf '%s\n' "$2" >"${STUB_DIR}/$(stub_key "$1").body"
}

# Make curl exit RC for URL after printing MSG on stderr.
serve_rc() {
    printf '%s\n' "$2" >"${STUB_DIR}/$(stub_key "$1").rc"
    printf '%s\n' "$3" >"${STUB_DIR}/$(stub_key "$1").err"
}

serve_good_gallery() {
    local base="https://$1/gallery/test-wedding"
    serve "${base}/" "200 OK" 'Cache-Control: no-cache' 'ETag: "v1"'
    serve "${base}/page1.html" "200 OK" \
        'Cache-Control: no-cache' 'ETag: "v1"'
    serve_body "${base}/page1.html" \
        "<div data-grid-index=\"${GRID}\"></div>"
    serve "${base}/${GRID}" "200 OK" \
        'Cache-Control: public, max-age=31536000'
}

U1() {
    printf 'https://%s%s' "${HOST1}" "$1"
}

# Serve a good personal-site under BASE, which ends with a slash.
# Its front page links a feed, then two stylesheets.
serve_good_personal() {
    local base="$1" page
    for page in "" gallery/ gallery; do
        serve "${base}${page}" "200 OK" \
            'Cache-Control: max-age=0' 'ETag: "p1"'
    done
    serve_body "${base}" '<link href="/feed.xml">
<link rel="stylesheet" href="/css/site-abc123.css">
<link rel="stylesheet" href="/css/post-def456.css">'
    serve "${base}css/site-abc123.css" "200 OK" \
        'Cache-Control: public, max-age=31536000'
}

# Serve a front page under BASE whose stylesheet is NAME.
serve_stylesheet_name() {
    serve_body "$1" "<link rel=\"stylesheet\" href=\"/css/$2\">"
}

# Run scripts/edge-check.sh with an invented config that lists HOST1.
run_script() {
    local config="${TEST_TMP}/config.toml"
    cat >"${config}" <<EOF
[source]
full_dir = "${TEST_TMP}"
web_dir = "${TEST_TMP}"
expected_count = 3
[output]
site_dir = "${TEST_TMP}/out"
collection_name = "test-wedding"
[galleria]
version = "v0.0.3"
[deploy]
storage_host = "storage.example.test"
pics_zone = "test-pics"
site_zone = "test-site"
gallery_urls = ["https://${HOST1}/gallery/"]
EOF
    run env MARCUSTACK_CONFIG="${config}" bash scripts/edge-check.sh
}

@test "gallery check passes on no-cache pages" {
    run edge_check_gallery
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"[1] ${PAGE_DIR}/page1.html"* ]]
    [[ "$output" != *"FAIL"* ]]
    [[ "$output" != *"${HOST1}"* ]]
}

@test "gallery check passes on max-age=0 pages" {
    serve "$(U1 "${PAGE_DIR}/")" "200 OK" \
        'Cache-Control: max-age=0, must-revalidate' 'ETag: "v1"'
    serve "$(U1 "${PAGE_DIR}/page1.html")" "200 OK" \
        'Cache-Control: max-age=0' 'ETag: "v1"'
    run edge_check_gallery
    [[ "$status" -eq 0 ]]
}

@test "gallery check matches max-age as its own token, not s-maxage" {
    serve "$(U1 "${PAGE_DIR}/")" "200 OK" \
        'Cache-Control: s-maxage=86400, max-age=0' 'ETag: "v1"'
    run edge_check_gallery
    [[ "$status" -eq 0 ]]
}

@test "gallery check fails a page with max-age=86400" {
    serve "$(U1 "${PAGE_DIR}/page1.html")" "200 OK" \
        'Cache-Control: max-age=86400' 'ETag: "v1"'
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"FAIL [1] ${PAGE_DIR}/page1.html"* ]]
    [[ "$output" != *"${HOST1}"* ]]
}

@test "gallery check fails a page with only s-maxage" {
    serve "$(U1 "${PAGE_DIR}/")" "200 OK" \
        'Cache-Control: s-maxage=0' 'ETag: "v1"'
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"FAIL [1] ${PAGE_DIR}/:"* ]]
}

@test "gallery check fails a page with no validator" {
    serve "$(U1 "${PAGE_DIR}/")" "200 OK" 'Cache-Control: no-cache'
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"FAIL [1] ${PAGE_DIR}/:"* ]]
}

@test "gallery check fails a page that is not 200" {
    serve "$(U1 "${PAGE_DIR}/")" "301 Moved Permanently" \
        'Cache-Control: no-cache' 'ETag: "v1"'
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"FAIL [1] ${PAGE_DIR}/:"* ]]
}

@test "gallery check uses If-Modified-Since for Last-Modified only" {
    serve "$(U1 "${PAGE_DIR}/")" "200 OK" \
        'Cache-Control: no-cache' 'Last-Modified: Tue, 01 Jan 2030 00:00:00 GMT'
    run edge_check_gallery
    [[ "$status" -eq 0 ]]
    grep -qi 'If-Modified-Since' "${STUB_DIR}/calls"
}

@test "gallery check sends If-None-Match when an ETag exists" {
    run edge_check_gallery
    [[ "$status" -eq 0 ]]
    grep -qi 'If-None-Match' "${STUB_DIR}/calls"
    run grep -qi 'If-Modified-Since' "${STUB_DIR}/calls"
    [[ "$status" -eq 1 ]]
}

@test "gallery check passes when the repeat request returns 200" {
    serve_cond "$(U1 "${PAGE_DIR}/page1.html")" "200 OK"
    run edge_check_gallery
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"ok"*"[1] ${PAGE_DIR}/page1.html"*"200 on repeat"* ]]
}

@test "gallery check reports 304 when the repeat request returns 304" {
    run edge_check_gallery
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"ok"*"[1] ${PAGE_DIR}/page1.html"*"304 on repeat"* ]]
}

@test "gallery check fails when the repeat request returns 404" {
    serve_cond "$(U1 "${PAGE_DIR}/page1.html")" "404 Not Found"
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"FAIL [1] ${PAGE_DIR}/page1.html"*"404"* ]]
}

@test "gallery check reports a failed repeat request by curl exit" {
    serve_rc_cond "$(U1 "${PAGE_DIR}/page1.html")" 28 \
        "curl: (28) timed out talking to ${HOST1}"
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"FAIL [1] ${PAGE_DIR}/page1.html"*"curl exit 28"* ]]
    [[ "$output" != *"${HOST1}"* ]]
}

@test "gallery check fails an asset below the minimum lifetime" {
    serve "$(U1 "${PAGE_DIR}/${GRID}")" "200 OK" \
        'Cache-Control: public, max-age=3600'
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"FAIL [1] ${PAGE_DIR}/${GRID}"* ]]
}

@test "gallery check passes an asset at exactly the minimum" {
    serve "$(U1 "${PAGE_DIR}/${GRID}")" "200 OK" \
        'Cache-Control: max-age=86400'
    run edge_check_gallery
    [[ "$status" -eq 0 ]]
}

@test "gallery check honours a lowered asset minimum" {
    serve "$(U1 "${PAGE_DIR}/${GRID}")" "200 OK" \
        'Cache-Control: max-age=1000'
    CFG_EDGE_ASSET_MIN_AGE=500
    run edge_check_gallery
    [[ "$status" -eq 0 ]]
}

@test "gallery check fails an asset with only s-maxage" {
    serve "$(U1 "${PAGE_DIR}/${GRID}")" "200 OK" \
        'Cache-Control: s-maxage=86400'
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"FAIL [1] ${PAGE_DIR}/${GRID}"* ]]
}

@test "gallery check fails when the grid index is not in page1" {
    serve_body "$(U1 "${PAGE_DIR}/page1.html")" "<p>no index</p>"
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"FAIL [1] ${PAGE_DIR}/page1.html"* ]]
    [[ "$output" == *"grid index not found"* ]]
    [[ "$output" == *"ok"*"[1] ${PAGE_DIR}/:"* ]]
}

@test "gallery check rejects an unsafe grid index name" {
    serve_body "$(U1 "${PAGE_DIR}/page1.html")" \
        '<div data-grid-index="../x.json"></div>'
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"grid index not found"* ]]
}

@test "gallery check reports a curl failure by path and exit code" {
    serve_rc "$(U1 "${PAGE_DIR}/")" 28 \
        "curl: (28) timed out talking to ${HOST1}"
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"FAIL [1] ${PAGE_DIR}/:"*"curl exit 28"* ]]
    [[ "$output" != *"${HOST1}"* ]]
    [[ "$output" != *"timed out"* ]]
}

@test "gallery check runs every check after a failure" {
    serve "$(U1 "${PAGE_DIR}/")" "200 OK" 'Cache-Control: max-age=86400'
    serve "$(U1 "${PAGE_DIR}/${GRID}")" "200 OK" 'Cache-Control: max-age=1'
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"FAIL [1] ${PAGE_DIR}/:"* ]]
    [[ "$output" == *"FAIL [1] ${PAGE_DIR}/${GRID}"* ]]
    [[ "$output" == *"ok"*"[1] ${PAGE_DIR}/page1.html"* ]]
}

@test "gallery check covers every entry, not only the first" {
    CFG_GALLERY_URLS="https://${HOST1}/gallery/
https://${HOST2}/galleries/"
    serve_good_gallery "${HOST2}"
    serve "https://${HOST2}/gallery/test-wedding/" "200 OK" \
        'Cache-Control: max-age=86400' 'ETag: "v1"'
    serve "https://${HOST2}/galleries/test-wedding/" "200 OK" \
        'Cache-Control: max-age=86400' 'ETag: "v1"'
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"FAIL [2] /galleries/test-wedding/:"* ]]
    [[ "$output" != *"FAIL [1]"* ]]
    [[ "$output" != *"${HOST1}"* ]]
    [[ "$output" != *"${HOST2}"* ]]
    grep -q "${HOST1}" "${STUB_DIR}/calls"
    grep -q "${HOST2}" "${STUB_DIR}/calls"
}

@test "gallery check fails naming gallery_urls when it is absent" {
    CFG_GALLERY_URLS=""
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
    [[ ! -e "${STUB_DIR}/calls" ]]
}

@test "gallery check sends no credentials and no verbose flags" {
    run edge_check_gallery
    [[ "$status" -eq 0 ]]
    run grep -qiE 'AccessKey|--header @| -v |--verbose|--trace' \
        "${STUB_DIR}/calls"
    [[ "$status" -eq 1 ]]
    run grep -qE ' -X |--upload-file|--data' "${STUB_DIR}/calls"
    [[ "$status" -eq 1 ]]
}

@test "gallery check bounds every request by the configured timeout" {
    CFG_EDGE_TIMEOUT_SECONDS=7
    run edge_check_gallery
    [[ "$status" -eq 0 ]]
    [[ "$(wc -l <"${STUB_DIR}/calls")" -gt 0 ]]
    [[ "$(grep -c -- '--max-time 7' "${STUB_DIR}/calls")" -eq \
        "$(wc -l <"${STUB_DIR}/calls")" ]]
    [[ "$(grep -c -- '--connect-timeout 7' "${STUB_DIR}/calls")" -eq \
        "$(wc -l <"${STUB_DIR}/calls")" ]]
}

@test "gallery check output is ASCII only" {
    serve "$(U1 "${PAGE_DIR}/")" "200 OK" 'Cache-Control: max-age=86400'
    run edge_check_gallery
    [[ "$status" -ne 0 ]]
    LC_ALL=C
    [[ "$output" != *[![:print:][:space:]]* ]]
}

@test "core checks any base with its own pages and assets" {
    local base="https://${HOST1}/docs-site/"
    serve "${base}guide/" "200 OK" 'Cache-Control: no-cache' 'ETag: "g"'
    serve "${base}static/app.css" "200 OK" 'Cache-Control: max-age=999999'
    run edge_check_site "[3]" "${base}" 86400 15 \
        -- guide/ -- static/app.css
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"[3] /docs-site/guide/"* ]]
    [[ "$output" == *"[3] /docs-site/static/app.css"* ]]
    [[ "$output" != *"${HOST1}"* ]]
}

@test "personal check passes on all pages and the first stylesheet" {
    serve_good_personal "$(U1 /)"
    run edge_check_personal "$(U1 /)" 86400 15
    [[ "$status" -eq 0 ]]
    [[ "${#lines[@]}" -eq 4 ]]
    [[ "${lines[0]}" == "ok   [personal] /: "* ]]
    [[ "${lines[1]}" == "ok   [personal] /gallery/: "* ]]
    [[ "${lines[2]}" == "ok   [personal] /gallery: "* ]]
    [[ "${lines[3]}" == "ok   [personal] /css/site-abc123.css: "* ]]
}

@test "personal check fails a page that does not revalidate" {
    serve_good_personal "$(U1 /)"
    serve "$(U1 /gallery)" "200 OK" \
        'Cache-Control: max-age=86400' 'ETag: "p1"'
    run edge_check_personal "$(U1 /)" 86400 15
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"FAIL [personal] /gallery: "* ]]
    [[ "$output" == *"ok   [personal] /css/site-abc123.css: "* ]]
}

@test "personal check without a stylesheet fails but checks the pages" {
    serve_good_personal "$(U1 /)"
    serve_body "$(U1 /)" "<h1>Home</h1>"
    run edge_check_personal "$(U1 /)" 86400 15
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"FAIL [personal] /: stylesheet not found"* ]]
    [[ "$output" == *"ok   [personal] /: "* ]]
    [[ "$output" == *"ok   [personal] /gallery/: "* ]]
    [[ "$output" == *"ok   [personal] /gallery: "* ]]
}

@test "personal check refuses a stylesheet name that is not plain" {
    local name
    serve_good_personal "$(U1 /)"
    for name in ../x.css .. .hidden.css "a.css?v=1"; do
        serve_stylesheet_name "$(U1 /)" "${name}"
        run edge_check_personal "$(U1 /)" 86400 15
        [[ "$status" -eq 1 ]]
        [[ "$output" == *"FAIL [personal] /: stylesheet not found"* ]]
    done
    run grep -c '/css/' "${STUB_DIR}/calls"
    [[ "$output" == "0" ]]
}

@test "edge-check.sh passes when both checks pass" {
    serve_good_personal "https://marcusgrant.se/"
    run_script
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"ok   [1] ${PAGE_DIR}/: "* ]]
    [[ "$output" == *"ok   [personal] /: "* ]]
}

@test "edge-check.sh checks personal-site after the gallery failed" {
    serve_good_personal "https://marcusgrant.se/"
    serve "$(U1 "${PAGE_DIR}/")" "200 OK" \
        'Cache-Control: max-age=86400' 'ETag: "v1"'
    run_script
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"FAIL [1] ${PAGE_DIR}/: "*"ok   [personal] /: "* ]]
}

@test "edge-check.sh fails when only personal-site fails" {
    run_script
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"ok   [1] ${PAGE_DIR}/: "*"FAIL [personal] /: "* ]]
}
