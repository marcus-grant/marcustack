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
    source scripts/lib/config.sh
    source scripts/lib/personal.sh
}

teardown() {
    rm -rf "${TEST_TMP}"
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
