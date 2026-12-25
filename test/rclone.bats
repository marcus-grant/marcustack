#!/usr/bin/env bats
# Tests for how rclone's flags and output follow the output mode.
# A stub rclone first on PATH records its argv, writes zone-bearing
# lines where a real one would, and exits with a chosen status. The
# zone is an invented value that must never reach the captured output.
#
# Author: Marcus Grant
# Created: 2026-12-04
# License: AGPL-3.0-or-later

ZONE="secretzone"

setup() {
    TEST_TMP="$(mktemp -d)"
    export TEST_TMP ZONE
    mkdir -p "${TEST_TMP}/bin"
    cat >"${TEST_TMP}/bin/rclone" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${TEST_TMP}/argv"
args=("$@")
logf=""
for ((i = 0; i < ${#args[@]}; i++)); do
    [[ "${args[i]}" == "--log-file" ]] && logf="${args[i + 1]}"
done
printf 'progress 50%%\rprogress 100%%\n'
line="INFO  : ${ZONE}/a.jpg: Copied (new)"
if [[ -n "${logf}" ]]; then
    printf '%s\n' "${line}" >>"${logf}"
    printf '%s\n' "${logf}" >"${TEST_TMP}/logpath"
    stat -c %a "${logf}" >"${TEST_TMP}/logmode"
else
    printf '%s\n' "${line}"
    printf 'ERROR : %s: not listed\n' "${ZONE}" >&2
fi
[[ -n "${STUB_ERR:-}" ]] &&
    printf 'ERROR : bucket %s not found\n' "${ZONE}" >&2
[[ -n "${STUB_KILL:-}" ]] && kill -TERM "${PPID}"
exit "${STUB_RC:-0}"
STUB
    chmod +x "${TEST_TMP}/bin/rclone"
    PATH="${TEST_TMP}/bin:${PATH}"
    source scripts/lib/upload.sh
}

teardown() {
    rm -rf "${TEST_TMP}"
}

sync_run() {
    run _rclone_redacted "${ZONE}" sync --checksum --config c.conf \
        /src "site:${ZONE}/dst"
}

@test "log mode: -v --stats 0, no progress, no log file" {
    output_init 0
    sync_run
    [[ "${status}" -eq 0 ]]
    local argv
    argv="$(<"${TEST_TMP}/argv")"
    [[ "${argv}" == "sync -v --stats 0 --checksum --config c.conf "* ]]
    [[ "${argv}" != *"--progress"* ]]
    [[ "${argv}" != *"--log-file"* ]]
}

@test "log mode: output is filtered and never names the zone" {
    output_init 0
    sync_run
    [[ "${output}" != *"${ZONE}"* ]]
    [[ "${output}" == *"INFO  : <site-zone>/a.jpg: Copied (new)"* ]]
    [[ "${output}" == *"ERROR : <site-zone>: not listed"* ]]
}

@test "terminal mode: --progress and a log file under /tmp" {
    output_init 1 1
    sync_run
    [[ "${status}" -eq 0 ]]
    local argv logpath
    argv="$(<"${TEST_TMP}/argv")"
    logpath="$(<"${TEST_TMP}/logpath")"
    [[ "${argv}" == "sync --progress --log-file ${logpath} "* ]]
    [[ "${logpath}" == /tmp/marcustack-rclone.* ]]
    [[ "${argv}" == *"--checksum --config c.conf"* ]]
}

@test "terminal mode: the log file is mode 600 while rclone runs" {
    output_init 1 1
    sync_run
    [[ "$(<"${TEST_TMP}/logmode")" == "600" ]]
}

@test "terminal mode: progress unfiltered, then filtered log lines" {
    output_init 1 1
    STUB_ERR=1 sync_run
    [[ "${output}" == *$'progress 50%\rprogress 100%'* ]]
    [[ "${output}" == *"progress 100%"*"INFO  : <site-zone>/a.jpg"* ]]
    [[ "${output}" == *"ERROR : bucket <site-zone> not found"* ]]
    [[ "${output}" != *"${ZONE}"* ]]
}

# Succeed when the stub recorded a log file path and that file is gone.
# Requiring the record keeps the check from passing vacuously.
log_file_removed() {
    [[ -s "${TEST_TMP}/logpath" ]] || return 1
    [[ ! -e "$(<"${TEST_TMP}/logpath")" ]]
}

@test "terminal mode: the temp file is gone after success" {
    output_init 1 1
    sync_run
    log_file_removed
}

@test "terminal mode: the temp file is gone after failure" {
    output_init 1 1
    STUB_RC=3 sync_run
    log_file_removed
    [[ "${output}" == *"INFO  : <site-zone>/a.jpg"* ]]
}

@test "terminal mode: the temp file is gone after SIGTERM mid-sync" {
    output_init 1 1
    STUB_KILL=1 sync_run
    [[ "${status}" -eq 143 ]]
    log_file_removed
}

@test "terminal mode: INT and TERM traps are restored after the sync" {
    output_init 1 1
    local before after
    before="$(trap -p INT TERM)"
    _rclone_redacted "${ZONE}" sync /src "site:${ZONE}/dst" >/dev/null 2>&1
    after="$(trap -p INT TERM)"
    [[ "${before}" == "${after}" ]]
    log_file_removed
}

@test "rclone's status is returned in both modes" {
    output_init 0
    STUB_RC=3 sync_run
    [[ "${status}" -eq 3 ]]
    output_init 1 1
    STUB_RC=3 sync_run
    [[ "${status}" -eq 3 ]]
}

@test "terminal mode with a failing mktemp falls back to log mode" {
    printf '#!/usr/bin/env bash\nexit 1\n' >"${TEST_TMP}/bin/mktemp"
    chmod +x "${TEST_TMP}/bin/mktemp"
    output_init 1 1
    sync_run
    [[ "${status}" -eq 0 ]]
    local argv
    argv="$(<"${TEST_TMP}/argv")"
    [[ "${argv}" == "sync -v --stats 0 "* ]]
    [[ "${argv}" != *"--progress"* ]]
    [[ "${argv}" != *"--log-file"* ]]
    [[ "${output}" != *"${ZONE}"* ]]
    [[ "${output}" == *"INFO  : <site-zone>/a.jpg"* ]]
}
