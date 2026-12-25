#!/usr/bin/env bats
# Tests for the emit function and its log and terminal renderers.
# Mode is driven by arguments, never by whether the suite runs in a
# terminal, and tput is a stub first on PATH.
#
# Author: Marcus Grant
# Created: 2026-12-03
# License: AGPL-3.0-or-later

setup() {
    TEST_TMP="$(mktemp -d)"
    export TEST_TMP
    mkdir -p "${TEST_TMP}/bin"
    cat >"${TEST_TMP}/bin/tput" <<'STUB'
#!/usr/bin/env bash
case "$1" in
setaf) printf '\033<C%s>' "$2" ;;
sgr0) printf '\033<R>' ;;
*) exit 1 ;;
esac
STUB
    printf '#!/usr/bin/env bash\nprintf "2026-12-03T10:20:30Z\\n"\n' \
        >"${TEST_TMP}/bin/date"
    chmod +x "${TEST_TMP}/bin/tput" "${TEST_TMP}/bin/date"
    PATH="${TEST_TMP}/bin:${PATH}"
    unset NO_COLOR
    source scripts/lib/output.sh
}

teardown() {
    rm -rf "${TEST_TMP}"
}

# Succeed only when the argument holds no ESC byte. A positive helper,
# because a bare `! cmd` never fails a bats test.
no_esc() {
    [[ "$1" != *$'\033'* ]]
}

# Emit to stderr and capture it; bats run merges stderr into output.
emit_run() {
    run output_emit "$@"
}

@test "log: timestamp, stage, status and detail on one line" {
    output_init 0
    emit_run galleria success "built 3 pages"
    [ "${status}" -eq 0 ]
    [ "${output}" = "2026-12-03T10:20:30Z galleria success built 3 pages" ]
}

@test "log: no stage padding" {
    output_init 0
    emit_run upload start "x"
    [ "${output}" = "2026-12-03T10:20:30Z upload start x" ]
}

@test "log: no ESC byte even with colour available" {
    output_init 0
    emit_run galleria failure "boom"
    no_esc "${output}"
    [[ "${output}" != *"<C"* ]]
}

@test "terminal colour off: no ESC byte, no timestamp" {
    output_init 1 1
    emit_run galleria failure "boom"
    no_esc "${output}"
    [[ "${output}" != *"2026-12-03"* ]]
    [[ "${output}" == *"galleria"*"failure boom" ]]
}

@test "terminal colour on: uses what tput returns" {
    output_init 1
    emit_run galleria success "ok"
    [[ "${output}" == *$'\033<C2>success\033<R>'* ]]
    emit_run galleria failure "no"
    [[ "${output}" == *$'\033<C1>failure\033<R>'* ]]
}

@test "terminal colour on: unknown status is uncoloured" {
    output_init 1
    emit_run galleria weird "x"
    [[ "${output}" != *"<C"* ]]
    [[ "${output}" == *"weird x" ]]
}

@test "NO_COLOR turns colour off and stays terminal" {
    NO_COLOR=1 output_init 1
    [ "${OUTPUT_MODE}" = "terminal" ]
    emit_run galleria success "ok"
    [[ "${output}" != *"<C"* ]]
}

@test "empty NO_COLOR leaves colour on" {
    NO_COLOR="" output_init 1
    [ "${OUTPUT_COLOR}" = "1" ]
}

@test "no-color input turns colour off and stays terminal" {
    output_init 1 1
    [ "${OUTPUT_MODE}" = "terminal" ]
    emit_run galleria success "ok"
    [[ "${output}" != *"<C"* ]]
}

@test "failing tput turns colour off and stays terminal" {
    printf '#!/usr/bin/env bash\nexit 1\n' >"${TEST_TMP}/bin/tput"
    output_init 1
    [ "${OUTPUT_MODE}" = "terminal" ]
    [ "${OUTPUT_COLOR}" = "0" ]
    emit_run galleria success "ok"
    no_esc "${output}"
    [[ "${output}" != *"<"* ]]
}

@test "terminal: stage names align into a column" {
    output_init 1 1
    emit_run upload start "a"
    local first="${output}"
    emit_run normpic-original start "b"
    local second="${output}"
    local col1="${first%start*}" col2="${second%start*}"
    [ "${#col1}" -eq "${#col2}" ]
}

@test "terminal: longest real stage name still aligns" {
    local longest="" name
    while read -r name; do
        [[ "${#name}" -gt "${#longest}" ]] && longest="${name}"
    done < <(grep -oE '^run_stage [a-z-]+' scripts/pipeline.sh |
        cut -d' ' -f2)
    [ -n "${longest}" ]
    output_init 1 1
    emit_run "${longest}" start "x"
    [ "${output}" = "${longest} start x" ]
    emit_run upload start "x"
    [[ "${output}" == "upload"" "*" start x" ]]
    [ "${#output}" -eq $((${#longest} + 8)) ]
}

@test "empty detail leaves no trailing space in either renderer" {
    output_init 0
    emit_run upload start
    [ "${output}" = "2026-12-03T10:20:30Z upload start" ]
    output_init 1 1
    emit_run upload start
    [ "${output}" = "$(printf '%-16s start' upload)" ]
}

@test "mode follows the fd 2 input" {
    output_init 1
    [ "${OUTPUT_MODE}" = "terminal" ]
    output_init 0
    [ "${OUTPUT_MODE}" = "log" ]
}

@test "stage.sh sources output.sh itself" {
    run bash -c 'source scripts/lib/stage.sh && declare -F output_emit'
    [ "${status}" -eq 0 ]
}

@test "sourcing output.sh again keeps the chosen mode and colour" {
    output_init 1 0
    source scripts/lib/output.sh
    [ "${OUTPUT_MODE}" = "terminal" ]
    [ "${OUTPUT_COLOR}" = "1" ]
    emit_run galleria success "ok"
    [[ "${output}" == *$'\033<C2>success\033<R>'* ]]
}
