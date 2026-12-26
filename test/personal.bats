#!/usr/bin/env bats
# Tests for personal_checkout. They use real git on local repositories
# in a temporary directory, with no user or system git config.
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
