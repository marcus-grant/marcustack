#!/usr/bin/env bats
# Tests for the personal-site build library. The checkout tests use
# real git on local repositories in a temporary directory, with no user
# or system git config. The config tests read an invented config file.
#
# Author: Marcus Grant
# Created: 2026-12-26
# License: AGPL-3.0-or-later

setup() {
    TEST_TMP="$(mktemp -d)"
    export HOME="${TEST_TMP}/home"
    mkdir -p "${HOME}"
    export GIT_CONFIG_GLOBAL=/dev/null
    export GIT_CONFIG_NOSYSTEM=1
    export GIT_AUTHOR_NAME="Test Author"
    export GIT_AUTHOR_EMAIL="author@example.invalid"
    export GIT_COMMITTER_NAME="Test Author"
    export GIT_COMMITTER_EMAIL="author@example.invalid"
    ORIGIN="${TEST_TMP}/origin"
    DIR="${TEST_TMP}/work dir/a/site"
    git init -q -b main "${ORIGIN}"
    printf 'one\n' >"${ORIGIN}/page.txt"
    printf 'build/\n' >"${ORIGIN}/.gitignore"
    git -C "${ORIGIN}" add page.txt .gitignore
    git -C "${ORIGIN}" commit -q -m one
    FIRST="$(git -C "${ORIGIN}" rev-parse HEAD)"
    CONFIG="${TEST_TMP}/config.toml"
    SPACED="${TEST_TMP}/my dir"
    mkdir -p "${SPACED}"
    make_fakes
    source scripts/lib/config.sh
    source scripts/lib/personal.sh
}

teardown() {
    rm -rf "${TEST_TMP}"
}

# Write fake node, npm, npx and uv into FAKE_BIN. They use only shell
# builtins, so a build test can run with FAKE_BIN as the whole PATH.
# Each logs its name, directory, arguments and the two build variables.
# FAKE_NODE_VERSION, FAKE_NPM_STATUS, FAKE_NPX_STATUS and FAKE_NPM_WARN
# control what they do.
make_fakes() {
    FAKE_BIN="${TEST_TMP}/fake-bin"
    export FAKE_LOG="${TEST_TMP}/fake.log"
    export FAKE_NODE_VERSION="22.13.0"
    mkdir -p "${FAKE_BIN}"
    : >"${FAKE_LOG}"
    printf '#!%s\n' "$(command -v bash)" >"${FAKE_BIN}/fake"
    cat >>"${FAKE_BIN}/fake" <<'FAKE'
name="${0##*/}"
printf '%s|%s|%s|%s|%s\n' "${name}" "${PWD}" "$*" \
    "${CONTENT_PATH:-}" "${GALLERY_INDEX_PATH:-}" >>"${FAKE_LOG}"
case "${name}" in
node) printf 'v%s\n' "${FAKE_NODE_VERSION}" ;;
npm)
    if [[ -n "${FAKE_NPM_WARN:-}" ]]; then
        printf 'npm warn blocked an install script\n' >&2
    fi
    exit "${FAKE_NPM_STATUS:-0}"
    ;;
npx) exit "${FAKE_NPX_STATUS:-0}" ;;
esac
exit 0
FAKE
    local tool
    for tool in node npm npx uv; do
        cp "${FAKE_BIN}/fake" "${FAKE_BIN}/${tool}"
        chmod +x "${FAKE_BIN}/${tool}"
    done
    rm "${FAKE_BIN}/fake"
    SITE="${SPACED}/site"
    CONTENT="${SPACED}/content"
    INDEX="${SPACED}/galleries.json"
    mkdir -p "${SITE}" "${CONTENT}"
}

# Run personal_build on SITE, CONTENT and INDEX with only the fakes.
run_build() {
    PATH="${FAKE_BIN}" run personal_build "${SITE}" "${CONTENT}" "${INDEX}"
}

# Write a valid built site to OUT, for the wedding collection.
make_site() {
    OUT="${SPACED}/site/_site"
    PERSONAL_COLLECTION="wedding"
    mkdir -p "${OUT}/gallery" "${OUT}/css" "${OUT}/post/one"
    local css='<link rel="stylesheet" href="/css/site-abc123.css">'
    printf '%s\n<h1>Home</h1>\n' "${css}" >"${OUT}/index.html"
    printf '%s\n<a href="%s">Wedding</a>\n' "${css}" \
        "https://marcusgrant.se/gallery/wedding/" \
        >"${OUT}/gallery/index.html"
    printf '<link rel="stylesheet" href="/css/post-def456.css">\n' \
        >"${OUT}/post/one/index.html"
    printf 'body {}\n' >"${OUT}/css/site-abc123.css"
    printf 'body {}\n' >"${OUT}/css/post-def456.css"
}

# Commit TEXT as page.txt on the origin's current branch; print its ID.
commit_to_origin() {
    printf '%s\n' "$1" >"${ORIGIN}/page.txt"
    git -C "${ORIGIN}" commit -q -am "$1"
    git -C "${ORIGIN}" rev-parse HEAD
}

SITE_SHA="1111111111111111111111111111111111111111"
CONTENT_SHA="2222222222222222222222222222222222222222"

# Write a valid config with invented values to CONFIG.
write_config() {
    cat >"${CONFIG}" <<EOF
[source]
expected_count = 42

[output]
collection_name = "wedding"

[personal]
site_commit = "${SITE_SHA}"
content_commit = "${CONTENT_SHA}"
gallery_title = "Wedding"
EOF
}

# Replace the line for KEY in CONFIG with LINE; no LINE deletes it.
set_line() {
    local key="$1" line="${2:-}" tmp="${CONFIG}.tmp"
    KEY="${key}" LINE="${line}" awk '
        $1 == ENVIRON["KEY"] {
            if (ENVIRON["LINE"] != "") print ENVIRON["LINE"]
            next
        }
        { print }
    ' "${CONFIG}" >"${tmp}"
    mv "${tmp}" "${CONFIG}"
}

# Assert that personal_config failed naming KEY, without VALUE if given.
assert_refused() {
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"$1"* ]]
    [[ -z "${2:-}" || "$output" != *"$2"* ]]
}

@test "personal_checkout clones an absent DIR and lands on COMMIT" {
    run personal_checkout "${DIR}" "${ORIGIN}" "${FIRST}"
    [[ "$status" -eq 0 ]]
    [[ "$(git -C "${DIR}" rev-parse HEAD)" == "${FIRST}" ]]
    [[ -z "$(git -C "${DIR}" status --porcelain)" ]]
}

@test "personal_checkout lands on COMMIT when main has moved past it" {
    commit_to_origin two
    run personal_checkout "${DIR}" "${ORIGIN}" "${FIRST}"
    [[ "$status" -eq 0 ]]
    [[ "$(git -C "${DIR}" rev-parse HEAD)" == "${FIRST}" ]]
    [[ "$(cat "${DIR}/page.txt")" == "one" ]]
}

@test "personal_checkout second run removes edited, untracked and ignored" {
    personal_checkout "${DIR}" "${ORIGIN}" "${FIRST}"
    printf 'edited\n' >"${DIR}/page.txt"
    printf 'x\n' >"${DIR}/untracked.txt"
    mkdir -p "${DIR}/build"
    printf 'x\n' >"${DIR}/build/old.html"
    run personal_checkout "${DIR}" "${ORIGIN}" "${FIRST}"
    [[ "$status" -eq 0 ]]
    [[ "$(cat "${DIR}/page.txt")" == "one" ]]
    [[ ! -e "${DIR}/untracked.txt" ]]
    [[ ! -e "${DIR}/build" ]]
}

@test "personal_checkout clean removes a symlink but leaves its target" {
    mkdir -p "${TEST_TMP}/target"
    printf 'keep\n' >"${TEST_TMP}/target/keep.txt"
    personal_checkout "${DIR}" "${ORIGIN}" "${FIRST}"
    ln -s "${TEST_TMP}/target" "${DIR}/link"
    run personal_checkout "${DIR}" "${ORIGIN}" "${FIRST}"
    [[ "$status" -eq 0 ]]
    [[ ! -L "${DIR}/link" ]]
    [[ "$(cat "${TEST_TMP}/target/keep.txt")" == "keep" ]]
}

@test "personal_checkout finds a commit fetched only on the second run" {
    personal_checkout "${DIR}" "${ORIGIN}" "${FIRST}"
    local second
    second="$(commit_to_origin two)"
    run personal_checkout "${DIR}" "${ORIGIN}" "${second}"
    [[ "$status" -eq 0 ]]
    [[ "$(git -C "${DIR}" rev-parse HEAD)" == "${second}" ]]
}

@test "personal_checkout refuses a plain folder inside another repository" {
    local outer="${TEST_TMP}/outer"
    git clone -q "${ORIGIN}" "${outer}"
    printf 'edited\n' >"${outer}/page.txt"
    mkdir -p "${outer}/inner"
    run personal_checkout "${outer}/inner" "${ORIGIN}" "${FIRST}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"top of its own repository"* ]]
    [[ "$(cat "${outer}/page.txt")" == "edited" ]]
}

@test "personal_checkout refuses a DIR whose origin is another URL" {
    local other="${TEST_TMP}/other"
    git clone -q "${ORIGIN}" "${other}"
    mkdir -p "${DIR%/*}"
    git clone -q "${other}" "${DIR}"
    printf 'edited\n' >"${DIR}/page.txt"
    run personal_checkout "${DIR}" "${ORIGIN}" "${FIRST}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"origin"* ]]
    [[ "$(cat "${DIR}/page.txt")" == "edited" ]]
}

@test "personal_checkout refuses a commit on another branch" {
    local side
    git -C "${ORIGIN}" checkout -q -b side
    side="$(commit_to_origin side)"
    git -C "${ORIGIN}" checkout -q main
    run personal_checkout "${DIR}" "${ORIGIN}" "${side}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"not on origin/main"* ]]
}

@test "personal_checkout refuses an unknown commit" {
    run personal_checkout "${DIR}" "${ORIGIN}" \
        "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"not on origin/main"* ]]
}

@test "personal_config sets all five variables from valid settings" {
    write_config
    personal_config "${CONFIG}"
    [[ "${PERSONAL_SITE_COMMIT}" == "${SITE_SHA}" ]]
    [[ "${PERSONAL_CONTENT_COMMIT}" == "${CONTENT_SHA}" ]]
    [[ "${PERSONAL_GALLERY_TITLE}" == "Wedding" ]]
    [[ "${PERSONAL_COLLECTION}" == "wedding" ]]
    [[ "${PERSONAL_PHOTO_COUNT}" == "42" ]]
}

@test "personal_config refuses a missing file naming it" {
    run personal_config "${TEST_TMP}/absent.toml"
    assert_refused "${TEST_TMP}/absent.toml"
}

@test "personal_config refuses a missing site_commit" {
    write_config
    set_line site_commit
    run personal_config "${CONFIG}"
    assert_refused site_commit
}

@test "personal_config refuses a missing content_commit" {
    write_config
    set_line content_commit
    run personal_config "${CONFIG}"
    assert_refused content_commit
}

@test "personal_config refuses a missing gallery_title" {
    write_config
    set_line gallery_title
    run personal_config "${CONFIG}"
    assert_refused gallery_title
}

@test "personal_config refuses a missing collection_name" {
    write_config
    set_line collection_name
    run personal_config "${CONFIG}"
    assert_refused collection_name
}

@test "personal_config refuses a missing expected_count" {
    write_config
    set_line expected_count
    run personal_config "${CONFIG}"
    assert_refused expected_count
}

@test "personal_config refuses a malformed site_commit" {
    write_config
    local upper="ABCDEF1111111111111111111111111111111111"
    set_line site_commit "site_commit = \"${upper}\""
    run personal_config "${CONFIG}"
    assert_refused site_commit "${upper}"
}

@test "personal_config refuses a malformed content_commit" {
    write_config
    set_line content_commit 'content_commit = "2222abc"'
    run personal_config "${CONFIG}"
    assert_refused content_commit 2222abc
}

@test "personal_config refuses an empty gallery_title" {
    write_config
    set_line gallery_title 'gallery_title = ""'
    run personal_config "${CONFIG}"
    assert_refused gallery_title
}

@test "personal_config refuses a malformed collection_name" {
    write_config
    set_line collection_name 'collection_name = "bad/name"'
    run personal_config "${CONFIG}"
    assert_refused collection_name bad/name
}

@test "personal_config refuses a malformed expected_count" {
    write_config
    set_line expected_count 'expected_count = 12x'
    run personal_config "${CONFIG}"
    assert_refused expected_count 12x
}

@test "personal_config refuses a collection_name starting with a dot" {
    write_config
    set_line collection_name 'collection_name = ".hidden"'
    run personal_config "${CONFIG}"
    assert_refused collection_name .hidden
}

@test "personal_config refuses an expected_count of 0" {
    write_config
    set_line expected_count 'expected_count = 0'
    run personal_config "${CONFIG}"
    assert_refused expected_count
}

@test "personal_config refuses a gallery_title with an escaped quote" {
    write_config
    set_line gallery_title 'gallery_title = "The \"Big\" Day"'
    run personal_config "${CONFIG}"
    assert_refused gallery_title Big
}

@test "personal_config refuses a gallery_title with a comment after it" {
    write_config
    set_line gallery_title 'gallery_title = "Wedding" # draft'
    run personal_config "${CONFIG}"
    assert_refused gallery_title draft
}

@test "personal_gallery_index writes the exact JSON" {
    PERSONAL_GALLERY_TITLE="Wedding"
    PERSONAL_COLLECTION="wedding"
    PERSONAL_PHOTO_COUNT="42"
    personal_gallery_index "${TEST_TMP}/galleries.json"
    local expected='[{"title":"Wedding",'
    expected+='"url":"https://marcusgrant.se/gallery/wedding/",'
    expected+='"photo_count":42}]'
    [[ "$(jq -c . "${TEST_TMP}/galleries.json")" == "${expected}" ]]
}

@test "personal_gallery_index keeps a title with quotes and an ampersand" {
    PERSONAL_GALLERY_TITLE='The "Big" Day & After'
    PERSONAL_COLLECTION="wedding"
    PERSONAL_PHOTO_COUNT="42"
    personal_gallery_index "${TEST_TMP}/galleries.json"
    [[ "$(jq -r '.[0].title' "${TEST_TMP}/galleries.json")" == \
        'The "Big" Day & After' ]]
}

@test "personal_gallery_index returns 1 writing into a missing folder" {
    PERSONAL_GALLERY_TITLE="Wedding"
    PERSONAL_COLLECTION="wedding"
    PERSONAL_PHOTO_COUNT="42"
    run personal_gallery_index "${TEST_TMP}/absent/galleries.json"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"${TEST_TMP}/absent/galleries.json"* ]]
}

@test "personal_build refuses when node is missing" {
    rm "${FAKE_BIN}/node"
    run_build
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"node"* ]]
    [[ "$(grep -c '^npm|' "${FAKE_LOG}")" -eq 0 ]]
}

@test "personal_build refuses node 22.9" {
    FAKE_NODE_VERSION="22.9.0"
    run_build
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"22.13"* ]]
    [[ "$(grep -c '^npm|' "${FAKE_LOG}")" -eq 0 ]]
}

@test "personal_build accepts node 22.13" {
    FAKE_NODE_VERSION="22.13.0"
    run_build
    [[ "$status" -eq 0 ]]
}

@test "personal_build accepts node 24.0" {
    FAKE_NODE_VERSION="24.0.0"
    run_build
    [[ "$status" -eq 0 ]]
}

@test "personal_build refuses when uv is missing" {
    rm "${FAKE_BIN}/uv"
    run_build
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"uv"* ]]
    [[ "$(grep -c '^npm|' "${FAKE_LOG}")" -eq 0 ]]
}

@test "personal_build runs npm ci then eleventy in SITE" {
    local before="${PWD}" lines
    PATH="${FAKE_BIN}" personal_build "${SITE}" "${CONTENT}" "${INDEX}"
    [[ "${PWD}" == "${before}" ]]
    [[ -z "${CONTENT_PATH:-}" && -z "${GALLERY_INDEX_PATH:-}" ]]
    mapfile -t lines < <(grep -E '^(npm|npx)\|' "${FAKE_LOG}")
    [[ "${#lines[@]}" -eq 2 ]]
    [[ "${lines[0]}" == "npm|${SITE}|ci||" ]]
    [[ "${lines[1]}" == \
        "npx|${SITE}|--no-install @11ty/eleventy|${CONTENT}|${INDEX}" ]]
}

@test "personal_build returns 1 and skips eleventy when npm ci fails" {
    export FAKE_NPM_STATUS=1
    run_build
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"npm ci"* ]]
    [[ "$(grep -c '^npx|' "${FAKE_LOG}")" -eq 0 ]]
}

@test "personal_build returns 1 when eleventy fails" {
    export FAKE_NPX_STATUS=1
    run_build
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"eleventy"* ]]
}

@test "personal_build succeeds when npm only warns about a blocked script" {
    export FAKE_NPM_WARN=1
    run_build
    [[ "$status" -eq 0 ]]
    grep -q '^npx|' "${FAKE_LOG}"
}

@test "personal_build refuses a SITE that does not exist" {
    SITE="${SPACED}/absent"
    run_build
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"${SITE}"* ]]
    [[ "$(grep -c '^npm|' "${FAKE_LOG}")" -eq 0 ]]
}

@test "personal_verify accepts a complete site" {
    make_site
    run personal_verify "${OUT}"
    [[ "$status" -eq 0 ]]
}

@test "personal_verify refuses a missing index.html" {
    make_site
    rm "${OUT}/index.html"
    run personal_verify "${OUT}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"${OUT}/index.html"* ]]
}

@test "personal_verify refuses an empty index.html" {
    make_site
    : >"${OUT}/index.html"
    run personal_verify "${OUT}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"${OUT}/index.html"* ]]
}

@test "personal_verify refuses a missing gallery page" {
    make_site
    rm "${OUT}/gallery/index.html"
    run personal_verify "${OUT}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"${OUT}/gallery/index.html"* ]]
}

@test "personal_verify refuses an empty gallery page" {
    make_site
    : >"${OUT}/gallery/index.html"
    run personal_verify "${OUT}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"${OUT}/gallery/index.html"* ]]
}

@test "personal_verify refuses a gallery page without the collection link" {
    make_site
    printf '<link rel="stylesheet" href="/css/site-abc123.css">\n' \
        >"${OUT}/gallery/index.html"
    run personal_verify "${OUT}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"/gallery/wedding/"* ]]
}

@test "personal_verify refuses the collection address outside an href" {
    make_site
    printf '<p>https://marcusgrant.se/gallery/wedding/</p>\n' \
        >"${OUT}/gallery/index.html"
    run personal_verify "${OUT}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"/gallery/wedding/"* ]]
}

@test "personal_verify matches the collection link as a fixed string" {
    make_site
    PERSONAL_COLLECTION="a.b"
    printf '<a href="https://marcusgrant.se/gallery/aXb/">A</a>\n' \
        >"${OUT}/gallery/index.html"
    run personal_verify "${OUT}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"/gallery/a.b/"* ]]
}

@test "personal_verify refuses a missing stylesheet linked from any page" {
    make_site
    rm "${OUT}/css/post-def456.css"
    run personal_verify "${OUT}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"/css/post-def456.css"* ]]
}

@test "personal_verify refuses a site that links no stylesheet" {
    make_site
    printf '<h1>Home</h1>\n' >"${OUT}/index.html"
    printf '<a href="https://marcusgrant.se/gallery/wedding/">W</a>\n' \
        >"${OUT}/gallery/index.html"
    printf '<p>Post</p>\n' >"${OUT}/post/one/index.html"
    run personal_verify "${OUT}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"/css/"* ]]
}
