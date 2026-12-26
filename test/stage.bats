#!/usr/bin/env bats
# tests/stage.bats
# Stage contract specs. See doc/v01.md.

setup() {
    STAGE_RUN_DIR="$(mktemp -d)"
    export STAGE_RUN_DIR
    mkdir -p "${STAGE_RUN_DIR}/../stage-bin-$$"
    STUB_BIN="${STAGE_RUN_DIR}/../stage-bin-$$"
    printf '#!/usr/bin/env bash\nprintf "2026-12-03T10:20:30Z\\n"\n' \
        >"${STUB_BIN}/date"
    chmod +x "${STUB_BIN}/date"
    PATH="${STUB_BIN}:${PATH}"
    source scripts/lib/output.sh
    source scripts/lib/stage.sh
    output_init 0
}

teardown() {
    rm -rf "$STAGE_RUN_DIR" "${STUB_BIN}"
}

@test "run_stage writes 'success' when the command exits 0" {
    run_stage noop -- true
    [ "$(cat "$STAGE_RUN_DIR/noop.status")" = "success" ]
}

@test "run_stage writes 'failure' when the command exits non-zero" {
    run_stage failing -- false
    [[ "$(cat "${STAGE_RUN_DIR}/failing.status")" == "failure" ]]
}

@test "run_stage returns 0 on failure per failure isolation" {
    run run_stage failing -- false
    [[ "$status" -eq 0 ]]
}

@test "run_stage reports a failure on stderr naming the stage" {
    run run_stage failing -- false
    [[ "$output" == *"failing"* ]]
}

@test "run_stage failure output omits command arguments" {
    run run_stage failing -- false /secret/path
    [[ "$output" != *"/secret/path"* ]]
}

@test "run_stage prints the start line before the command output" {
    emit() { echo MARKER; }
    run run_stage s -- emit
    [[ "${lines[0]}" == "2026-12-03T10:20:30Z s start" ]]
    [[ "${lines[1]}" == "MARKER" ]]
}

@test "run_stage success line carries the elapsed seconds" {
    bump() { SECONDS=$((SECONDS + 5)); }
    run run_stage s -- bump
    [[ "${lines[-1]}" == "2026-12-03T10:20:30Z s success 5s" ]]
}

@test "run_stage failure prints one end line with elapsed seconds" {
    run run_stage s -- false
    [[ "${#lines[@]}" -eq 2 ]]
    [[ "${lines[1]}" =~ ^2026-12-03T10:20:30Z\ s\ failure\ [0-9]+s$ ]]
}

@test "run_stage lines carry no ESC byte in the log renderer" {
    run run_stage s -- false
    [[ "$output" != *$'\033'* ]]
}

@test "run_stage lines align and carry no timestamp in the terminal renderer" {
    output_init 1 1
    run run_stage s -- true
    [[ "${lines[0]}" =~ ^s\ {16}start$ ]]
    [[ "${lines[1]}" =~ ^s\ {15}\ success\ [0-9]+s$ ]]
}

@test "run_stage success output omits command arguments" {
    run run_stage s -- true /secret/path
    [[ "$output" != *"/secret/path"* ]]
}

@test "halt_on_failure exits 1 naming the caller and run dir on failure" {
    echo success >"${STAGE_RUN_DIR}/one.status"
    echo failure >"${STAGE_RUN_DIR}/two.status"
    run halt_on_failure build
    [[ "$status" -eq 1 ]]
    [[ "$output" == *" build failure "* ]]
    [[ "$output" == *"${STAGE_RUN_DIR}"* ]]
}

@test "halt_on_failure returns 0 when every stage succeeded" {
    echo success >"${STAGE_RUN_DIR}/one.status"
    echo success >"${STAGE_RUN_DIR}/two.status"
    run halt_on_failure build
    [[ "$status" -eq 0 ]]
}

@test "halt_on_failure returns 0 when there are no stages" {
    run halt_on_failure build
    [[ "$status" -eq 0 ]]
}

@test "run_stage fails naming STAGE_RUN_DIR when unset" {
    unset STAGE_RUN_DIR
    run run_stage anything -- true
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"STAGE_RUN_DIR"* ]]
}

@test "run_stage fails when STAGE_RUN_DIR does not exist" {
    STAGE_RUN_DIR="${STAGE_RUN_DIR}/absent"
    run run_stage anything -- true
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"STAGE_RUN_DIR"* ]]
}
