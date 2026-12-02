#!/usr/bin/env bats

setup() {
    TEST_TMP="$(mktemp -d)"
    export TEST_TMP
    mkdir -p "${TEST_TMP}/full" "${TEST_TMP}/web" "${TEST_TMP}/out"
    cat >"${TEST_TMP}/config.toml" <<'TOML'
[source]
full_dir = "FULL"
web_dir = "WEB"
expected_count = 3
[output]
site_dir = "OUT"
collection_name = "test-wedding"
[normpic]
version = "v0.1.1"
[galleria]
version = "v0.0.3"
[deploy]
storage_host = "storage.example.test"
pics_zone = "test-pics"
site_zone = "test-site"
TOML
    sed -i "s|FULL|${TEST_TMP}/full|; s|WEB|${TEST_TMP}/web|; \
s|OUT|${TEST_TMP}/out|" "${TEST_TMP}/config.toml"
}

teardown() {
    rm -rf "${TEST_TMP}"
}

@test "load_config exposes every configured value" {
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -eq 0 ]]

    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_FULL_DIR" == "${TEST_TMP}/full" ]]
    [[ "$CFG_WEB_DIR" == "${TEST_TMP}/web" ]]
    [[ "$CFG_EXPECTED_COUNT" == "3" ]]
    [[ "$CFG_SITE_DIR" == "${TEST_TMP}/out" ]]
    [[ "$CFG_COLLECTION_NAME" == "test-wedding" ]]
}

@test "load_config fails naming a missing config file" {
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/absent.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"${TEST_TMP}/absent.toml"* ]]
}

@test "load_config fails naming an empty config file" {
    : >"${TEST_TMP}/empty.toml"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/empty.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"full_dir"* ]]
}

@test "load_config fails naming a nonexistent source dir" {
    sed -i "s|${TEST_TMP}/full|${TEST_TMP}/absent|" \
        "${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"${TEST_TMP}/absent"* ]]
}

@test "load_config accepts a source dir containing a space" {
    mkdir -p "${TEST_TMP}/with space"
    sed -i "s|${TEST_TMP}/full|${TEST_TMP}/with space|" \
        "${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -eq 0 ]]
}

@test "load_config resolves a relative path against repo root" {
    sed -i "s|${TEST_TMP}/out|_build/test-out|" \
        "${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_SITE_DIR" == "$(git rev-parse --show-toplevel)/_build/test-out" ]]
}

@test "load_config leaves an absolute path unchanged" {
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_SITE_DIR" == "${TEST_TMP}/out" ]]
}

@test "load_config exposes site_dir and deploy values" {
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_SITE_DIR" == "${TEST_TMP}/out" ]]
    [[ "$CFG_GALLERIA_VERSION" == "v0.0.3" ]]
    [[ "$CFG_STORAGE_HOST" == "storage.example.test" ]]
    [[ "$CFG_PICS_ZONE" == "test-pics" ]]
    [[ "$CFG_SITE_ZONE" == "test-site" ]]
    [[ "$CFG_PICS_HDR" == */gallery/pics.hdr ]]
}

@test "load_config fails naming a missing site_dir" {
    sed -i '/^site_dir/d' "${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"site_dir"* ]]
}

@test "load_config exposes stall_seconds when set" {
    sed -i '/^\[deploy\]/a stall_seconds = 30' "${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_STALL_SECONDS" == "30" ]]
}

@test "load_config defaults stall_seconds to 60 when absent" {
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_STALL_SECONDS" == "60" ]]
}

@test "load_config fails naming a non-integer stall_seconds" {
    sed -i '/^\[deploy\]/a stall_seconds = abc' "${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"stall_seconds"* ]]
}

@test "load_config fails naming a zero stall_seconds" {
    sed -i '/^\[deploy\]/a stall_seconds = 0' "${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"stall_seconds"* ]]
}

@test "load_config defaults site_transport to rclone when absent" {
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_SITE_TRANSPORT" == "rclone" ]]
}

@test "load_config exposes site_transport when set to curl" {
    sed -i '/^\[deploy\]/a site_transport = "curl"' "${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_SITE_TRANSPORT" == "curl" ]]
}

@test "load_config fails naming an unknown site_transport" {
    sed -i '/^\[deploy\]/a site_transport = "ftp"' "${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"site_transport"* ]]
}

@test "load_config sets the rclone config path under XDG_CONFIG_HOME" {
    source scripts/lib/config.sh
    XDG_CONFIG_HOME="${TEST_TMP}/xdg" load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_RCLONE_CONF" == "${TEST_TMP}/xdg/marcustack/gallery/rclone.conf" ]]
}

@test "load_config loads when no rclone config file exists" {
    source scripts/lib/config.sh
    XDG_CONFIG_HOME="${TEST_TMP}/xdg" \
        run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -eq 0 ]]
    [[ ! -e "${TEST_TMP}/xdg/marcustack/gallery/rclone.conf" ]]
}

@test "load_config exposes rclone_stall_seconds when set" {
    # Add `rclone_stall_seconds = 5` under [deploy].
    # Assert CFG_RCLONE_STALL_SECONDS is 5.
    sed -i '/^\[deploy\]/a rclone_stall_seconds = 5' "${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_RCLONE_STALL_SECONDS" == "5" ]]
}

@test "load_config defaults rclone_stall_seconds to 10 when absent" {
    # No key added.
    # Assert CFG_RCLONE_STALL_SECONDS is 10.
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_RCLONE_STALL_SECONDS" == "10" ]]
}

@test "load_config fails naming a non-integer rclone_stall_seconds" {
    # Add `rclone_stall_seconds = abc`.
    # Assert nonzero status and output containing rclone_stall_seconds.
    sed -i '/^\[deploy\]/a rclone_stall_seconds = abc' "${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"rclone_stall_seconds"* ]]
}

@test "load_config fails naming a zero rclone_stall_seconds" {
    # Add `rclone_stall_seconds = 0`.
    # Assert nonzero status and output containing rclone_stall_seconds.
    sed -i '/^\[deploy\]/a rclone_stall_seconds = 0' "${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"rclone_stall_seconds"* ]]
}

# Insert raw text after the [deploy] header of the test config.
add_deploy() {
    printf '%s\n' "$1" >"${TEST_TMP}/ins"
    sed -i "/^\[deploy\]/r ${TEST_TMP}/ins" "${TEST_TMP}/config.toml"
}

@test "load_config leaves gallery_urls empty when absent" {
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -eq 0 ]]
    load_config "${TEST_TMP}/config.toml"
    [[ -z "$CFG_GALLERY_URLS" ]]
}

@test "load_config exposes gallery_urls newline-separated in order" {
    add_deploy 'gallery_urls = ["https://a.example.b-cdn.net/gallery/", "https://a.example.b-cdn.net/galleries/"]'
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    mapfile -t urls <<<"${CFG_GALLERY_URLS}"
    [[ "${#urls[@]}" -eq 2 ]]
    [[ "${urls[0]}" == "https://a.example.b-cdn.net/gallery/" ]]
    [[ "${urls[1]}" == "https://a.example.b-cdn.net/galleries/" ]]
}

@test "load_config accepts gallery_urls without spaces and a trailing comma" {
    add_deploy 'gallery_urls = ["https://a.example.b-cdn.net/g/","https://b.example.b-cdn.net/h/",]'
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    mapfile -t urls <<<"${CFG_GALLERY_URLS}"
    [[ "${#urls[@]}" -eq 2 ]]
    [[ "${urls[1]}" == "https://b.example.b-cdn.net/h/" ]]
}

@test "load_config ignores gallery_urls in another table" {
    printf '[other]\ngallery_urls = ["http://bad"]\n' >>"${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ -z "$CFG_GALLERY_URLS" ]]
}

@test "load_config fails naming an empty gallery_urls array" {
    add_deploy 'gallery_urls = []'
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
}

@test "load_config fails naming a blank gallery_urls array" {
    add_deploy 'gallery_urls = [ ]'
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
}

# Assert gallery_urls loaded as exactly the given entries, in order.
assert_urls() {
    local -a got=()
    local var=CFG_GALLERY_URLS
    mapfile -t got <<<"${!var}"
    [[ "${#got[@]}" -eq "$#" ]]
    local i=0
    for want in "$@"; do
        [[ "${got[i]}" == "${want}" ]]
        i=$((i + 1))
    done
}

@test "load_config reads the live multi-line gallery_urls shape" {
    add_deploy "$(printf 'gallery_urls = [\n    "https://a.example/gallery/",\n    "https://a.example/galleries/",\n]')"
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    assert_urls "https://a.example/gallery/" "https://a.example/galleries/"
}

@test "load_config reads a tab-indented multi-line gallery_urls" {
    add_deploy "$(printf 'gallery_urls = [\n\t"https://a.example/g/",\n\t"https://a.example/h/"\n\t]')"
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    assert_urls "https://a.example/g/" "https://a.example/h/"
}

@test "load_config reads several values on one line of a multi-line array" {
    add_deploy "$(printf 'gallery_urls = [\n  "https://a.example/g/", "https://a.example/h/",\n  "https://a.example/i/",\n]')"
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    assert_urls "https://a.example/g/" "https://a.example/h/" \
        "https://a.example/i/"
}

@test "load_config reads gallery_urls with blank lines inside" {
    add_deploy "$(printf 'gallery_urls = [\n\n  "https://a.example/g/",\n\n  "https://a.example/h/",\n\n]')"
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    assert_urls "https://a.example/g/" "https://a.example/h/"
}

@test "load_config skips comment lines and comments after values" {
    add_deploy "$(printf 'gallery_urls = [ # first\n  # a comment line\n  "https://a.example/g/", # after value\n  "https://a.example/h/" # last, no comma\n]')"
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    assert_urls "https://a.example/g/" "https://a.example/h/"
}

@test "load_config keeps a hash inside a quoted gallery_urls entry" {
    add_deploy 'gallery_urls = ["https://a.example/#frag/"] # trailing'
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    assert_urls "https://a.example/#frag/"
}

@test "load_config accepts trailing space and comment after a single-line ]" {
    add_deploy 'gallery_urls = ["https://a.example/g/"]   # the gallery'
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    assert_urls "https://a.example/g/"
}

@test "load_config accepts trailing space after a single-line ]" {
    add_deploy 'gallery_urls = ["https://a.example/g/"]   '
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    assert_urls "https://a.example/g/"
}

@test "load_config accepts trailing space and comment after a multi-line ]" {
    add_deploy "$(printf 'gallery_urls = [\n  "https://a.example/g/",\n]   # end')"
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    assert_urls "https://a.example/g/"
}

@test "load_config accepts gallery_urls without spaces around =" {
    add_deploy 'gallery_urls=["https://a.example/g/"]'
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    assert_urls "https://a.example/g/"
}

@test "load_config fails naming an array unclosed at end of file" {
    printf 'gallery_urls = [\n  "https://leak.example.b-cdn.net/g/",\n' \
        >>"${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
    [[ "$output" != *"leak.example"* ]]
}

@test "load_config fails naming an array unclosed before a table header" {
    printf 'gallery_urls = [\n  "https://leak.example.b-cdn.net/g/",\n[other]\nk = 1\n' \
        >>"${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
    [[ "$output" != *"leak.example"* ]]
}

@test "load_config names position 2 for a non-string entry on line two" {
    add_deploy "$(printf 'gallery_urls = [\n  "https://ok.example.b-cdn.net/g/",\n  https://leak.example.b-cdn.net/g/,\n]')"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
    [[ "$output" == *"2"* ]]
    [[ "$output" != *"leak.example"* ]]
    [[ "$output" != *"ok.example"* ]]
}

@test "load_config fails naming an empty multi-line gallery_urls" {
    add_deploy "$(printf 'gallery_urls = [\n]')"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
}

@test "load_config fails naming a comment-only gallery_urls array" {
    add_deploy "$(printf 'gallery_urls = [\n  # "https://leak.example.b-cdn.net/g/",\n]')"
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
    [[ "$output" != *"leak.example"* ]]
}

@test "load_config fails naming content after the closing bracket" {
    add_deploy 'gallery_urls = ["https://leak.example.b-cdn.net/g/"] junk'
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
    [[ "$output" != *"leak.example"* ]]
}

@test "load_config ignores a multi-line gallery_urls in another table" {
    printf '[other]\ngallery_urls = [\n  "http://leak.example.b-cdn.net/"\n]\n' \
        >>"${TEST_TMP}/config.toml"
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ -z "$CFG_GALLERY_URLS" ]]
}

@test "load_config fails naming an empty-valued gallery_urls" {
    add_deploy 'gallery_urls ='
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
}

@test "load_config rejects an http gallery_urls entry by position" {
    add_deploy 'gallery_urls = ["https://ok.example.b-cdn.net/g/", "http://leak.example.b-cdn.net/g/"]'
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
    [[ "$output" == *"2"* ]]
    [[ "$output" != *"leak.example"* ]]
    [[ "$output" != *"ok.example"* ]]
}

@test "load_config rejects a gallery_urls entry without trailing slash" {
    add_deploy 'gallery_urls = ["https://ok.example.b-cdn.net/g/", "https://leak.example.b-cdn.net/g"]'
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
    [[ "$output" == *"2"* ]]
    [[ "$output" != *"leak.example"* ]]
}

@test "load_config rejects an unquoted gallery_urls entry" {
    add_deploy 'gallery_urls = [https://leak.example.b-cdn.net/g/]'
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
    [[ "$output" != *"leak.example"* ]]
}

@test "load_config rejects a scalar gallery_urls without leaking" {
    add_deploy 'gallery_urls = "https://leak.example.b-cdn.net/g/"'
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"gallery_urls"* ]]
    [[ "$output" != *"leak.example"* ]]
}

@test "load_config defaults the edge keys when absent" {
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_EDGE_ASSET_MIN_AGE" == "86400" ]]
    [[ "$CFG_EDGE_TIMEOUT_SECONDS" == "15" ]]
}

@test "load_config exposes edge_asset_min_age when set" {
    add_deploy 'edge_asset_min_age = 3600'
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_EDGE_ASSET_MIN_AGE" == "3600" ]]
}

@test "load_config exposes edge_timeout_seconds when set" {
    add_deploy 'edge_timeout_seconds = 5'
    source scripts/lib/config.sh
    load_config "${TEST_TMP}/config.toml"
    [[ "$CFG_EDGE_TIMEOUT_SECONDS" == "5" ]]
}

@test "load_config fails naming a zero edge_asset_min_age" {
    add_deploy 'edge_asset_min_age = 0'
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"edge_asset_min_age"* ]]
}

@test "load_config fails naming a non-integer edge_asset_min_age" {
    add_deploy 'edge_asset_min_age = abc'
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"edge_asset_min_age"* ]]
}

@test "load_config fails naming a zero edge_timeout_seconds" {
    add_deploy 'edge_timeout_seconds = 0'
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"edge_timeout_seconds"* ]]
}

@test "load_config fails naming a non-integer edge_timeout_seconds" {
    add_deploy 'edge_timeout_seconds = 1.5'
    source scripts/lib/config.sh
    run load_config "${TEST_TMP}/config.toml"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"edge_timeout_seconds"* ]]
}
