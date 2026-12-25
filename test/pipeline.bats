#!/usr/bin/env bats

setup() {
    TEST_TMP="$(mktemp -d)"
    export TEST_TMP
    REPO_ROOT="$(git rev-parse --show-toplevel)"
    mkdir -p "${TEST_TMP}/bin" "${TEST_TMP}/full" "${TEST_TMP}/web"
    cat >"${TEST_TMP}/bin/normpic" <<'STUB'
#!/usr/bin/env bash
echo "normpic $*" >>"${STUB_LOG}"
STUB
    cat >"${TEST_TMP}/bin/uv" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-} ${2:-}" == "tool list" ]]; then
    printf '%s\n' "${STUB_UV_LIST-normpic v0.1.1}"
    exit 0
fi
echo "uv $*" >>"${STUB_LOG}"
STUB
    cat >"${TEST_TMP}/bin/date" <<'STUB'
#!/usr/bin/env bash
case "$*" in
*%Y-%m-%dT*) printf '2026-12-03T10:20:30Z\n' ;;
*) exec /usr/bin/env -i /bin/date "$@" ;;
esac
STUB
    chmod +x "${TEST_TMP}/bin/"*
    export STUB_LOG="${TEST_TMP}/stub.log"
    touch "${STUB_LOG}"
    cat >"${TEST_TMP}/config.toml" <<TOML
[source]
full_dir = "${TEST_TMP}/full"
web_dir = "${TEST_TMP}/web"
expected_count = 3
[output]
site_dir = "${TEST_TMP}/site"
collection_name = "test-wedding"
[normpic]
version = "v0.1.1"
[galleria]
version = "v0.0.2"
[deploy]
storage_host = "storage.example.test"
pics_zone = "test-pics"
site_zone = "test-site"
TOML
    export MARCUSTACK_CONFIG="${TEST_TMP}/config.toml"
    export PATH="${TEST_TMP}/bin:${PATH}"
    hash -r
}

teardown() {
    rm -rf "${TEST_TMP}"
}

@test "pipeline invokes normpic with per-kind dest dirs" {
    run bash "${REPO_ROOT}/scripts/pipeline.sh"
    grep -q -- "--dest-dir ${TEST_TMP}/site/pics/test-wedding/original" \
        "${STUB_LOG}"
    grep -q -- "--dest-dir ${TEST_TMP}/site/pics/test-wedding/display" \
        "${STUB_LOG}"
}

@test "pipeline header is the first line and names installed normpic" {
    run bash "${REPO_ROOT}/scripts/pipeline.sh"
    [[ "${lines[0]}" == \
        "2026-12-03T10:20:30Z pipeline info galleria v0.0.2, normpic v0.1.1" ]]
}

@test "pipeline header survives normpic not installed" {
    export STUB_UV_LIST=""
    run bash "${REPO_ROOT}/scripts/pipeline.sh"
    [[ "$output" == *"pipeline info galleria v0.0.2, normpic not installed"* ]]
}

@test "pipeline halt line names the run dir in the log renderer" {
    run bash "${REPO_ROOT}/scripts/pipeline.sh"
    [[ "$output" == *"2026-12-03T10:20:30Z pipeline failure a stage failed; see "*"/runs/"* ]]
}

@test "pipeline log renderer lines carry no ESC byte" {
    run bash "${REPO_ROOT}/scripts/pipeline.sh"
    [[ "$output" != *$'\033'* ]]
}

@test "pipeline's own lines are emit calls, not echo" {
    run grep -n 'echo' "${REPO_ROOT}/scripts/pipeline.sh"
    [[ "$status" -ne 0 ]]
    grep -q 'output_emit pipeline success "all stages succeeded"' \
        "${REPO_ROOT}/scripts/pipeline.sh"
}

@test "pipeline rejects an unknown argument before loading config" {
    export MARCUSTACK_CONFIG="${TEST_TMP}/absent.toml"
    run bash "${REPO_ROOT}/scripts/pipeline.sh" --bogus
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"pipeline failure unknown argument: --bogus"* ]]
    [[ "$output" != *"config file not found"* ]]
    [[ ! -s "${STUB_LOG}" ]]
}

# A pty is the only way to make fd 2 a terminal without depending on
# where the suite runs. The stub tput emits ESC bytes, so their
# presence or absence shows whether colour was on.
pty_run() {
    command -v script >/dev/null || {
        echo "script (util-linux) is required for this test" >&2
        return 1
    }
    printf '#!/usr/bin/env bash\nprintf "\\033[1m"\n' >"${TEST_TMP}/bin/tput"
    chmod +x "${TEST_TMP}/bin/tput"
    # /bin/sh reads no startup files, so the stubs stay first on PATH.
    SHELL=/bin/sh script -qec \
        "bash '${REPO_ROOT}/scripts/pipeline.sh' $1" /dev/null
}

@test "pipeline colours on a terminal and --no-color turns it off" {
    run pty_run ""
    [[ "$output" == *$'\033'* ]]
    run pty_run "--no-color"
    grep -q '^normpic ' "${STUB_LOG}"
    [[ "$output" != *$'\033'* ]]
    [[ "$output" == *"pipeline"*"galleria v0.0.2"* ]]
}

@test "just pipeline and just deploy pass their arguments through" {
    command -v just >/dev/null || {
        echo "just is required for this test" >&2
        return 1
    }
    run just --justfile "${REPO_ROOT}/justfile" --dry-run deploy --no-color
    [[ "$output" == *"scripts/pipeline.sh --no-color"* ]]
    run just --justfile "${REPO_ROOT}/justfile" --dry-run pipeline --no-color
    [[ "$output" == *"scripts/pipeline.sh --no-color"* ]]
}

@test "pipeline galleria stage uses the configured pin" {
    # shellcheck disable=SC2016 # greps for the literal text, not its value
    grep -q 'galleria@${CFG_GALLERIA_VERSION}' \
        "${REPO_ROOT}/scripts/pipeline.sh"
    # shellcheck disable=SC2016 # greps for the literal text, not its value
    grep -q -- '--output-dir "${CFG_SITE_DIR}"' \
        "${REPO_ROOT}/scripts/pipeline.sh"
}

@test "pipeline galleria stage disables validation explicitly" {
    grep -q -- '--no-validate' "${REPO_ROOT}/scripts/pipeline.sh"
}

@test "pipeline galleria stage runs the console script" {
    grep -Eq '^[[:space:]]+galleria build' \
        "${REPO_ROOT}/scripts/pipeline.sh"
    run grep -q 'python -m galleria' "${REPO_ROOT}/scripts/pipeline.sh"
    [[ "$status" -ne 0 ]]
}

@test "pipeline upload stage passes the configured stall timeout" {
    # shellcheck disable=SC2016 # greps for the literal text, not its value
    grep -A6 'run_stage upload' "${REPO_ROOT}/scripts/pipeline.sh" |
        grep -q '"${CFG_STALL_SECONDS}"'
}

# shellcheck disable=SC2016 # greps for the literal text, not its value
@test "pipeline upload stage passes the transport and rclone values" {
    local block
    block="$(grep -A8 'run_stage upload' "${REPO_ROOT}/scripts/pipeline.sh")"
    grep -q '"${CFG_SITE_TRANSPORT}"' <<<"${block}"
    grep -q '"${CFG_RCLONE_CONF}"' <<<"${block}"
    grep -q '"${CFG_RCLONE_STALL_SECONDS}"' <<<"${block}"
}

@test "pipeline does not upload when verification fails" {
    run bash "${REPO_ROOT}/scripts/pipeline.sh"
    [[ "$status" -ne 0 ]]
}
