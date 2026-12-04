#!/usr/bin/env bats
# shellcheck disable=SC2329 # stubs are called indirectly by the code tested

setup() {
    TEST_TMP="$(mktemp -d)"
    export TEST_TMP
    TS="2026-12-03T10:20:30Z"
    mkdir -p "${TEST_TMP}/datebin"
    printf '#!/bin/bash\nprintf "%s\\n"\n' "${TS}" \
        >"${TEST_TMP}/datebin/date"
    chmod +x "${TEST_TMP}/datebin/date"
    PATH="${TEST_TMP}/datebin:${PATH}"
    source scripts/lib/upload.sh
    mkdir -p "${TEST_TMP}/local"
    echo alpha >"${TEST_TMP}/local/a.jpg"
    echo beta >"${TEST_TMP}/local/b.jpg"
    LISTING="${TEST_TMP}/listing"
    export LISTING
}

teardown() {
    rm -rf "${TEST_TMP}"
}

sum_of() {
    sha256sum <"$1" | cut -d' ' -f1
}

stub_upload_dir() {
    _upload_dir() { echo "$3 $4 $5 $6 $7 $8" >>"${TEST_TMP}/calls"; }
}

stub_upload_dir_failing() {
    _upload_dir() {
        echo "$3 $4 $5 $6 $7 $8" >>"${TEST_TMP}/calls"
        return 1
    }
}

run_upload_pics_stubbed() {
    stub_upload_dir
    touch "${TEST_TMP}/p.hdr"
    upload_pics "${TEST_TMP}/p.hdr" host pz /site c 7
}

run_upload_site_curl_stubbed() {
    stub_upload_dir
    touch "${TEST_TMP}/s.hdr"
    upload_site_curl "${TEST_TMP}/s.hdr" host sz /site c 7
}

@test "plan puts every file against an empty listing" {
    : >"${LISTING}"
    run upload_plan_dir "${TEST_TMP}/local" "${LISTING}" 0 0
    [[ "$output" == *"put a.jpg"* ]]
    [[ "$output" == *"put b.jpg"* ]]
}

@test "plan skips a file whose checksum matches" {
    printf '%s  a.jpg\n' "$(sum_of "${TEST_TMP}/local/a.jpg")" \
        >"${LISTING}"
    run upload_plan_dir "${TEST_TMP}/local" "${LISTING}" 0 0
    [[ "$output" == *"skip a.jpg"* ]]
    [[ "$output" == *"put b.jpg"* ]]
}

@test "plan puts a file whose checksum differs" {
    printf '%s  a.jpg\n' "$(sum_of "${TEST_TMP}/local/b.jpg")" \
        >"${LISTING}"
    run upload_plan_dir "${TEST_TMP}/local" "${LISTING}" 0 0
    [[ "$output" == *"put a.jpg"* ]]
}

@test "plan matches uppercase remote checksums" {
    sum_of "${TEST_TMP}/local/a.jpg" | tr '[:lower:]' '[:upper:]' |
        xargs -I{} printf '%s  a.jpg\n' {} >"${LISTING}"
    run upload_plan_dir "${TEST_TMP}/local" "${LISTING}" 0 0
    [[ "$output" == *"skip a.jpg"* ]]
}

@test "plan deletes a remote file absent locally" {
    printf -- '-  gone.jpg\n' >"${LISTING}"
    run upload_plan_dir "${TEST_TMP}/local" "${LISTING}" 0 0
    [[ "$output" == *"del gone.jpg"* ]]
}

@test "skip-existing mode never deletes and never re-puts" {
    printf -- '-  a.jpg\n-  gone.jpg\n' >"${LISTING}"
    run upload_plan_dir "${TEST_TMP}/local" "${LISTING}" 1 0
    [[ "$output" == *"skip a.jpg"* ]]
    [[ "$output" != *"del"* ]]
    [[ "$output" != *"put a.jpg"* ]]
}

@test "exclude mode leaves manifest.json unmentioned" {
    echo m >"${TEST_TMP}/local/manifest.json"
    : >"${LISTING}"
    run upload_plan_dir "${TEST_TMP}/local" "${LISTING}" 1 1
    [[ "$output" != *"manifest.json"* ]]
}

@test "plan handles a filename containing a space" {
    echo s >"${TEST_TMP}/local/my pic.jpg"
    : >"${LISTING}"
    run upload_plan_dir "${TEST_TMP}/local" "${LISTING}" 0 0
    [[ "$output" == *"put my pic.jpg"* ]]
}

@test "upload_site_curl mirrors gallery pages to galleries" {
    run_upload_site_curl_stubbed
    run cat "${TEST_TMP}/calls"
    [[ "${output}" == *"sz /site/gallery/c gallery/c 0 0"* ]]
    [[ "${output}" == *"sz /site/gallery/c/pic gallery/c/pic 0 0"* ]]
    [[ "${output}" == *"sz /site/gallery/c galleries/c 0 0"* ]]
    [[ "${output}" == *"sz /site/gallery/c/pic galleries/c/pic 0 0"* ]]
}

@test "upload_site_curl sends only gallery pages under galleries" {
    run_upload_site_curl_stubbed
    run awk '$3 ~ /^galleries\// && $2 ~ /^\/site\/gallery\//' \
        "${TEST_TMP}/calls"
    [[ "$(wc -l <<<"${output}")" -eq 2 ]]
    run awk '$3 ~ /^galleries\// && $2 !~ /^\/site\/gallery\//' \
        "${TEST_TMP}/calls"
    [[ -z "${output}" ]]
}

make_curl_stub() {
    mkdir -p "${TEST_TMP}/bin"
    cat >"${TEST_TMP}/bin/curl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${TEST_TMP}/curl.log"
out=""
while [[ $# -gt 0 ]]; do
    [[ "$1" == "-o" ]] && out="$2"
    shift
done
[[ -n "${out}" ]] && printf '%s' "${STUB_BODY:-}" >"${out}"
printf '%s' "${STUB_CODE:-200}"
exit "${STUB_RC:-0}"
STUB
    chmod +x "${TEST_TMP}/bin/curl"
    PATH="${TEST_TMP}/bin:${PATH}"
}

@test "_bunny_ls lists files only on 200" {
    make_curl_stub
    # shellcheck disable=SC2030,SC2031 # each bats test is its own subshell
    export STUB_CODE=200
    local file='{"IsDirectory":false,"ObjectName":"a.jpg","Checksum":"ABC"}'
    local dir='{"IsDirectory":true,"ObjectName":"d"}'
    # shellcheck disable=SC2030,SC2031 # each bats test is its own subshell
    export STUB_BODY="[${file},${dir}]"
    run _bunny_ls hdr host secretzone some/path
    [[ "$status" -eq 0 ]]
    [[ "$output" == "ABC  a.jpg" ]]
}

@test "_bunny_ls fails naming the path and status on 401" {
    make_curl_stub
    # shellcheck disable=SC2030,SC2031 # each bats test is its own subshell
    export STUB_CODE=401
    # shellcheck disable=SC2030,SC2031 # each bats test is its own subshell
    export STUB_BODY='{"Message":"Unauthorized"}'
    run _bunny_ls hdr host secretzone some/path
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"some/path"* ]]
    [[ "$output" == *"401"* ]]
    [[ "$output" != *"secretzone"* ]]
    [[ "$output" != *"host"* ]]
}

@test "_bunny_ls fails naming the path when curl exits nonzero" {
    make_curl_stub
    # shellcheck disable=SC2030,SC2031 # each bats test is its own subshell
    export STUB_CODE=200
    # shellcheck disable=SC2030,SC2031 # each bats test is its own subshell
    export STUB_BODY='[]'
    export STUB_RC=7
    run _bunny_ls hdr host secretzone some/path
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"some/path"* ]]
}

@test "_upload_dir executes no plan when the listing fails" {
    _bunny_ls() { return 1; }
    _bunny_put() { echo "$4" >>"${TEST_TMP}/puts"; }
    run _upload_dir hdr host zone "${TEST_TMP}/local" rdir 0 0
    [[ "$status" -ne 0 ]]
    [[ ! -s "${TEST_TMP}/puts" ]]
}

@test "_upload_dir stops at the first failed put" {
    _bunny_ls() { :; }
    _bunny_put() {
        echo "$4" >>"${TEST_TMP}/puts"
        return 1
    }
    run _upload_dir hdr host zone "${TEST_TMP}/local" rdir 0 0
    [[ "$status" -ne 0 ]]
    [[ "$(wc -l <"${TEST_TMP}/puts")" -eq 1 ]]
}

@test "_upload_dir fails when a delete fails" {
    _bunny_ls() { echo "abc  gone.jpg"; }
    _bunny_put() { return 0; }
    _bunny_rm() { return 1; }
    run _upload_dir hdr host zone "${TEST_TMP}/local" rdir 0 0
    [[ "$status" -ne 0 ]]
}

@test "upload_pics stops at the first failing directory" {
    stub_upload_dir_failing
    touch "${TEST_TMP}/p.hdr"
    run upload_pics "${TEST_TMP}/p.hdr" host pz /site c 7
    [[ "$status" -ne 0 ]]
    [[ "$(wc -l <"${TEST_TMP}/calls")" -eq 1 ]]
}

@test "upload_site_curl stops at the first failing directory" {
    stub_upload_dir_failing
    touch "${TEST_TMP}/s.hdr"
    run upload_site_curl "${TEST_TMP}/s.hdr" host sz /site c 7
    [[ "$status" -ne 0 ]]
    [[ "$(wc -l <"${TEST_TMP}/calls")" -eq 1 ]]
}

@test "upload_pics calls _upload_dir only with the pics zone" {
    run_upload_pics_stubbed
    [[ "$(wc -l <"${TEST_TMP}/calls")" -eq 2 ]]
    [[ "$(awk '$1 != "pz"' "${TEST_TMP}/calls" | wc -l)" -eq 0 ]]
}

@test "upload_site_curl calls _upload_dir only with the site zone" {
    run_upload_site_curl_stubbed
    [[ "$(wc -l <"${TEST_TMP}/calls")" -eq 6 ]]
    [[ "$(awk '$1 != "sz"' "${TEST_TMP}/calls" | wc -l)" -eq 0 ]]
}

@test "upload_pics fails naming its unreadable header file" {
    stub_upload_dir
    run upload_pics "${TEST_TMP}/missing.hdr" host pz /site c 7
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"${TEST_TMP}/missing.hdr"* ]]
    [[ ! -e "${TEST_TMP}/calls" ]]
}

@test "upload_site_curl fails naming its unreadable header file" {
    stub_upload_dir
    run upload_site_curl "${TEST_TMP}/missing.hdr" host sz /site c 7
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"${TEST_TMP}/missing.hdr"* ]]
    [[ ! -e "${TEST_TMP}/calls" ]]
}

@test "upload_site fails on an unreadable site header before any upload" {
    stub_upload_dir
    touch "${TEST_TMP}/p.hdr"
    run upload_site "${TEST_TMP}/p.hdr" "${TEST_TMP}/missing.hdr" host \
        pz sz /site c 7 curl "${TEST_TMP}/r.conf" 5
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"${TEST_TMP}/missing.hdr"* ]]
    [[ ! -e "${TEST_TMP}/calls" ]]
}

@test "upload_site fails on an unreadable pics header before any upload" {
    stub_upload_dir
    touch "${TEST_TMP}/s.hdr"
    run upload_site "${TEST_TMP}/missing.hdr" "${TEST_TMP}/s.hdr" host \
        pz sz /site c 7 curl "${TEST_TMP}/r.conf" 5
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"${TEST_TMP}/missing.hdr"* ]]
    [[ ! -e "${TEST_TMP}/calls" ]]
}

@test "upload_site curl runs pics then curl site, each with its args" {
    upload_pics() { echo "pics $*" >>"${TEST_TMP}/halves"; }
    upload_site_curl() { echo "curl $*" >>"${TEST_TMP}/halves"; }
    upload_site_rclone() { echo "rclone $*" >>"${TEST_TMP}/halves"; }
    touch "${TEST_TMP}/p.hdr" "${TEST_TMP}/s.hdr"
    run upload_site "${TEST_TMP}/p.hdr" "${TEST_TMP}/s.hdr" host \
        pz sz /site c 7 curl "${TEST_TMP}/r.conf" 5
    [[ "$status" -eq 0 ]]
    mapfile -t halves <"${TEST_TMP}/halves"
    [[ "${#halves[@]}" -eq 2 ]]
    [[ "${halves[0]}" == "pics ${TEST_TMP}/p.hdr host pz /site c 7" ]]
    [[ "${halves[1]}" == "curl ${TEST_TMP}/s.hdr host sz /site c 7" ]]
}

# Stubs both site halves and pics, logging each call to halves.
# Creates readable pics and site header files and an rclone config,
# and puts a fake rclone on PATH.
stub_halves_for_transport() {
    upload_pics() { echo "pics $*" >>"${TEST_TMP}/halves"; }
    upload_site_curl() { echo "curl $*" >>"${TEST_TMP}/halves"; }
    upload_site_rclone() { echo "rclone $*" >>"${TEST_TMP}/halves"; }
    touch "${TEST_TMP}/p.hdr" "${TEST_TMP}/s.hdr" "${TEST_TMP}/r.conf"
    make_rclone_stub
}

@test "upload_site rclone runs pics then rclone site, each with its args" {
    stub_halves_for_transport
    run upload_site "${TEST_TMP}/p.hdr" "${TEST_TMP}/s.hdr" host \
        pz sz /site c 7 rclone "${TEST_TMP}/r.conf" 5
    [[ "$status" -eq 0 ]]
    mapfile -t halves <"${TEST_TMP}/halves"
    [[ "${#halves[@]}" -eq 2 ]]
    [[ "${halves[0]}" == "pics ${TEST_TMP}/p.hdr host pz /site c 7" ]]
    [[ "${halves[1]}" == "rclone ${TEST_TMP}/r.conf sz /site c 5" ]]
}

@test "upload_site rclone runs with a missing site header file" {
    stub_halves_for_transport
    run upload_site "${TEST_TMP}/p.hdr" "${TEST_TMP}/missing.hdr" host \
        pz sz /site c 7 rclone "${TEST_TMP}/r.conf" 5
    [[ "$status" -eq 0 ]]
    [[ "$(wc -l <"${TEST_TMP}/halves")" -eq 2 ]]
}

@test "upload_site curl runs with no rclone and no rclone config" {
    stub_halves_for_transport
    rm -f "${TEST_TMP}/r.conf" "${TEST_TMP}/bin/rclone"
    PATH="${TEST_TMP}/nobin" run upload_site "${TEST_TMP}/p.hdr" \
        "${TEST_TMP}/s.hdr" host pz sz /site c 7 curl \
        "${TEST_TMP}/r.conf" 5
    [[ "$status" -eq 0 ]]
    [[ "$(wc -l <"${TEST_TMP}/halves")" -eq 2 ]]
}

@test "upload_site rclone fails naming an unreadable rclone config" {
    stub_halves_for_transport
    run upload_site "${TEST_TMP}/p.hdr" "${TEST_TMP}/s.hdr" host \
        pz sz /site c 7 rclone "${TEST_TMP}/missing.conf" 5
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"${TEST_TMP}/missing.conf"* ]]
    [[ ! -e "${TEST_TMP}/halves" ]]
}

@test "upload_site rclone fails naming rclone when it is not on PATH" {
    stub_halves_for_transport
    PATH="${TEST_TMP}/datebin" run upload_site "${TEST_TMP}/p.hdr" \
        "${TEST_TMP}/s.hdr" host pz sz /site c 7 rclone \
        "${TEST_TMP}/r.conf" 5
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"rclone not found on PATH"* ]]
    [[ ! -e "${TEST_TMP}/halves" ]]
}

@test "upload_site fails naming an unknown transport before any half" {
    stub_halves_for_transport
    run upload_site "${TEST_TMP}/p.hdr" "${TEST_TMP}/s.hdr" host \
        pz sz /site c 7 ftp "${TEST_TMP}/r.conf" 5
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"ftp"* ]]
    [[ ! -e "${TEST_TMP}/halves" ]]
}

@test "upload_site does not run the site half when pics fails" {
    upload_pics() {
        echo pics >>"${TEST_TMP}/halves"
        return 1
    }
    upload_site_curl() { echo site >>"${TEST_TMP}/halves"; }
    touch "${TEST_TMP}/p.hdr" "${TEST_TMP}/s.hdr"
    run upload_site "${TEST_TMP}/p.hdr" "${TEST_TMP}/s.hdr" host \
        pz sz /site c 7 curl "${TEST_TMP}/r.conf" 5
    [[ "$status" -ne 0 ]]
    [[ "$(cat "${TEST_TMP}/halves")" == "pics" ]]
}

stage_upload_with_put() {
    source scripts/lib/stage.sh
    STAGE_RUN_DIR="${TEST_TMP}/run"
    mkdir -p "${STAGE_RUN_DIR}" "${TEST_TMP}/site/pics/c/original"
    echo x >"${TEST_TMP}/site/pics/c/original/x.jpg"
    touch "${TEST_TMP}/p.hdr" "${TEST_TMP}/s.hdr"
    _bunny_ls() { :; }
    _bunny_rm() { return 0; }
}

@test "run_stage records failure when an upload put fails" {
    stage_upload_with_put
    _bunny_put() { return 1; }
    run_stage upload -- upload_site "${TEST_TMP}/p.hdr" \
        "${TEST_TMP}/s.hdr" host pz sz "${TEST_TMP}/site" c 7 curl \
        "${TEST_TMP}/r.conf" 5 2>/dev/null
    [[ "$(cat "${STAGE_RUN_DIR}/upload.status")" == "failure" ]]
}

@test "run_stage records success when every upload put succeeds" {
    stage_upload_with_put
    _bunny_put() { return 0; }
    run_stage upload -- upload_site "${TEST_TMP}/p.hdr" \
        "${TEST_TMP}/s.hdr" host pz sz "${TEST_TMP}/site" c 7 curl \
        "${TEST_TMP}/r.conf" 5 2>/dev/null
    [[ "$(cat "${STAGE_RUN_DIR}/upload.status")" == "success" ]]
}

@test "_bunny_ls passes the stall and connect limits" {
    make_curl_stub
    run _bunny_ls hdr host zone p 7
    [[ "$(cat "${TEST_TMP}/curl.log")" == *"--speed-limit 1 --speed-time 7"* ]]
    [[ "$(cat "${TEST_TMP}/curl.log")" == *"--connect-timeout 7"* ]]
}

@test "_bunny_put passes the stall and connect limits" {
    make_curl_stub
    # shellcheck disable=SC2030,SC2031 # each bats test is its own subshell
    export STUB_CODE=201
    run _bunny_put hdr host zone rp "${TEST_TMP}/local/a.jpg" 7
    [[ "$status" -eq 0 ]]
    [[ "$(cat "${TEST_TMP}/curl.log")" == *"--speed-limit 1 --speed-time 7"* ]]
    [[ "$(cat "${TEST_TMP}/curl.log")" == *"--connect-timeout 7"* ]]
}

@test "_bunny_rm passes the stall and connect limits" {
    make_curl_stub
    run _bunny_rm hdr host zone rp 7
    [[ "$status" -eq 0 ]]
    [[ "$(cat "${TEST_TMP}/curl.log")" == *"--speed-limit 1 --speed-time 7"* ]]
    [[ "$(cat "${TEST_TMP}/curl.log")" == *"--connect-timeout 7"* ]]
}

@test "_upload_dir forwards the stall to ls, put and rm" {
    _bunny_ls() {
        echo "ls $5" >>"${TEST_TMP}/fwd"
        echo "abc  gone.jpg"
    }
    _bunny_put() { echo "put $6" >>"${TEST_TMP}/fwd"; }
    _bunny_rm() { echo "rm $5" >>"${TEST_TMP}/fwd"; }
    run _upload_dir hdr host zone "${TEST_TMP}/local" rdir 0 0 7
    [[ "$status" -eq 0 ]]
    [[ "$(sort -u "${TEST_TMP}/fwd")" == $'ls 7\nput 7\nrm 7' ]]
}

@test "upload_pics forwards the stall to every directory" {
    run_upload_pics_stubbed
    [[ "$(wc -l <"${TEST_TMP}/calls")" -eq 2 ]]
    [[ "$(grep -vc ' 7$' "${TEST_TMP}/calls")" -eq 0 ]]
}

@test "upload_site_curl forwards the stall to every directory" {
    run_upload_site_curl_stubbed
    [[ "$(wc -l <"${TEST_TMP}/calls")" -eq 6 ]]
    [[ "$(grep -vc ' 7$' "${TEST_TMP}/calls")" -eq 0 ]]
}

@test "upload_plan_dir returns 0 for an all-skip directory" {
    mkdir -p "${TEST_TMP}/one"
    echo alpha >"${TEST_TMP}/one/a.jpg"
    printf '%s  a.jpg\n' "$(sum_of "${TEST_TMP}/one/a.jpg")" >"${LISTING}"
    run upload_plan_dir "${TEST_TMP}/one" "${LISTING}" 0 0
    [[ "$status" -eq 0 ]]
    [[ "$output" == "skip a.jpg" ]]
}

progress_scenario() {
    printf '%s  a.jpg\n' "$(sum_of "${TEST_TMP}/local/a.jpg")" >"${LISTING}"
    echo "abc  gone.jpg" >>"${LISTING}"
    _bunny_ls() { cat "${LISTING}"; }
    _bunny_put() { echo "did put ${4##*/}"; }
    _bunny_rm() { echo "did del ${4##*/}"; }
}

@test "_upload_dir prints the plan line before any transfer line" {
    progress_scenario
    run _upload_dir hdr host zone "${TEST_TMP}/local" rdir 0 0 7
    [[ "$status" -eq 0 ]]
    [[ "${lines[0]}" == "${TS} upload info rdir: put 1, del 1, skip 1" ]]
}

@test "_upload_dir numbers transfers in plan order" {
    progress_scenario
    run _upload_dir hdr host zone "${TEST_TMP}/local" rdir 0 0 7
    [[ "${#lines[@]}" -eq 5 ]]
    [[ "${lines[1]}" == "${TS} upload info rdir: put 1/2 b.jpg" ]]
    [[ "${lines[2]}" == "did put b.jpg" ]]
    [[ "${lines[3]}" == "${TS} upload info rdir: del 2/2 gone.jpg" ]]
    [[ "${lines[4]}" == "did del gone.jpg" ]]
}

@test "_upload_dir prints only the plan line when all files skip" {
    progress_scenario
    {
        printf '%s  a.jpg\n' "$(sum_of "${TEST_TMP}/local/a.jpg")"
        printf '%s  b.jpg\n' "$(sum_of "${TEST_TMP}/local/b.jpg")"
    } >"${LISTING}"
    run _upload_dir hdr host zone "${TEST_TMP}/local" rdir 0 0 7
    [[ "$status" -eq 0 ]]
    [[ "$output" == "${TS} upload info rdir: put 0, del 0, skip 2" ]]
}

@test "_upload_dir prints a filename containing a space whole" {
    mkdir -p "${TEST_TMP}/sp"
    echo x >"${TEST_TMP}/sp/my pic.jpg"
    _bunny_ls() { :; }
    _bunny_put() { :; }
    run _upload_dir hdr host zone "${TEST_TMP}/sp" rdir 0 0 7
    [[ "${lines[1]}" == "${TS} upload info rdir: put 1/1 my pic.jpg" ]]
}

@test "_upload_dir prints no transfer line after a failed put" {
    _bunny_ls() { :; }
    _bunny_put() { return 1; }
    run _upload_dir hdr host zone "${TEST_TMP}/local" rdir 0 0 7
    [[ "$status" -ne 0 ]]
    [[ "${lines[-1]}" == "${TS} upload info rdir: put 1/2 a.jpg" ]]
    [[ "$output" != *"2/2"* ]]
}

@test "_upload_dir output never contains the host or zone" {
    progress_scenario
    run _upload_dir hdr secrethost secretzone "${TEST_TMP}/local" rdir 0 0 7
    [[ "$output" == *"upload info rdir:"* ]]
    [[ "$output" != *"secrethost"* ]]
    [[ "$output" != *"secretzone"* ]]
}

@test "_upload_dir fails the directory when planning fails" {
    _bunny_ls() { :; }
    upload_plan_dir() { return 1; }
    _bunny_put() { echo called >>"${TEST_TMP}/called"; }
    _bunny_rm() { echo called >>"${TEST_TMP}/called"; }
    run _upload_dir hdr host zone "${TEST_TMP}/local" rdir 0 0 7
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"${TS} upload failure rdir: planning failed"* ]]
    [[ ! -e "${TEST_TMP}/called" ]]
}

@test "_upload_dir removes its temp files on success and failure" {
    mkdir "${TEST_TMP}/tmp"
    progress_scenario
    TMPDIR="${TEST_TMP}/tmp" run _upload_dir hdr host zone \
        "${TEST_TMP}/local" rdir 0 0 7
    [[ "$status" -eq 0 ]]
    [[ -z "$(ls -A "${TEST_TMP}/tmp")" ]]
    _bunny_put() { return 1; }
    TMPDIR="${TEST_TMP}/tmp" run _upload_dir hdr host zone \
        "${TEST_TMP}/local" rdir 0 0 7
    [[ "$status" -ne 0 ]]
    [[ -z "$(ls -A "${TEST_TMP}/tmp")" ]]
}

@test "upload_site_rclone fails naming rclone when it is not installed" {
    touch "${TEST_TMP}/rclone.conf"
    PATH="${TEST_TMP}/datebin" run upload_site_rclone \
        "${TEST_TMP}/rclone.conf" sz /site c 10
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"rclone not found on PATH"* ]]
}

# Test helper for upload_site_rclone tests.
# Creates a fake rclone on PATH that logs each call.
make_rclone_stub() {
    mkdir -p "${TEST_TMP}/bin"
    cat >"${TEST_TMP}/bin/rclone" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${TEST_TMP}/rclone.log"
[[ -n "${STUB_OUT:-}" ]] && printf '%s\n' "${STUB_OUT}" >&2
exit "${STUB_RC:-0}"
STUB
    chmod +x "${TEST_TMP}/bin/rclone"
    PATH="${TEST_TMP}/bin:${PATH}"
}

@test "upload_site_rclone fails naming an unreadable rclone config" {
    make_rclone_stub
    run upload_site_rclone "${TEST_TMP}/missing.conf" sz /site c 10
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"${TEST_TMP}/missing.conf"* ]]
    [[ ! -e "${TEST_TMP}/rclone.log" ]]
}

@test "upload_site_rclone syncs the four site directories in order" {
    make_rclone_stub
    touch "${TEST_TMP}/rclone.conf"
    run upload_site_rclone "${TEST_TMP}/rclone.conf" sz /site c 7
    [[ "$status" -eq 0 ]]
    local f="sync -v --stats 0 --checksum --config ${TEST_TMP}/rclone.conf"
    f+=" --contimeout 7s --timeout 7s"
    printf '%s\n' \
        "${f} /site/pics/c/preview site:sz/pics/c/preview" \
        "${f} /site/pics/c/thumb site:sz/pics/c/thumb" \
        "${f} /site/gallery/c site:sz/gallery/c" \
        "${f} /site/gallery/c site:sz/galleries/c" \
        >"${TEST_TMP}/expected"
    diff "${TEST_TMP}/expected" "${TEST_TMP}/rclone.log"
}

@test "upload_site_rclone stops at the first failing sync" {
    make_rclone_stub
    touch "${TEST_TMP}/rclone.conf"
    STUB_RC=1 run upload_site_rclone "${TEST_TMP}/rclone.conf" sz /site c 7
    [[ "$status" -ne 0 ]]
    [[ "$(wc -l <"${TEST_TMP}/rclone.log")" -eq 1 ]]
}

@test "upload_site_rclone never prints the zone name" {
    make_rclone_stub
    touch "${TEST_TMP}/rclone.conf"
    STUB_OUT='Put "http://h/secret-zone/x": connection refused' \
        run upload_site_rclone "${TEST_TMP}/rclone.conf" \
        secret-zone /site c 7
    [[ "$status" -eq 0 ]]
    [[ "$output" != *"secret-zone"* ]]
    [[ "$output" == *'Put "http://h/<site-zone>/x"'* ]]
}

@test "upload.sh sources output.sh itself" {
    run bash -c 'source scripts/lib/upload.sh && declare -F output_emit'
    [[ "$status" -eq 0 ]]
}

@test "_bunny_ls reports a failed listing as one failure line" {
    make_curl_stub
    STUB_CODE=401 run _bunny_ls hdr secrethost secretzone some/path 7
    [[ "$status" -ne 0 ]]
    [[ "$output" == "${TS} upload failure listing failed (401): some/path" ]]
}

@test "_bunny_ls reports an unreadable listing as a failure line" {
    make_curl_stub
    STUB_CODE=200 STUB_BODY='not json' \
        run _bunny_ls hdr secrethost secretzone some/path 7
    [[ "$status" -ne 0 ]]
    [[ "${lines[-1]}" == \
        "${TS} upload failure listing unreadable: some/path" ]]
}

@test "_bunny_put reports a failed put as one failure line" {
    make_curl_stub
    STUB_CODE=500 run _bunny_put hdr secrethost secretzone rp \
        "${TEST_TMP}/local/a.jpg" 7
    [[ "$status" -ne 0 ]]
    [[ "$output" == "${TS} upload failure upload failed (500): rp" ]]
}

@test "_bunny_rm reports a failed delete as one failure line" {
    make_curl_stub
    STUB_CODE=500 run _bunny_rm hdr secrethost secretzone rp 7
    [[ "$status" -ne 0 ]]
    [[ "$output" == "${TS} upload failure delete failed (500): rp" ]]
}

@test "every unreadable header file is one failure line naming its path" {
    stub_upload_dir
    touch "${TEST_TMP}/p.hdr" "${TEST_TMP}/s.hdr"
    local want="${TS} upload failure header file not readable:"
    want+=" ${TEST_TMP}/missing.hdr"
    run upload_pics "${TEST_TMP}/missing.hdr" host pz /site c 7
    [[ "$output" == "${want}" ]]
    run upload_site_curl "${TEST_TMP}/missing.hdr" host sz /site c 7
    [[ "$output" == "${want}" ]]
    run upload_site "${TEST_TMP}/missing.hdr" "${TEST_TMP}/s.hdr" host \
        pz sz /site c 7 curl "${TEST_TMP}/r.conf" 5
    [[ "$output" == "${want}" ]]
}

@test "rclone precheck failures are one failure line each" {
    touch "${TEST_TMP}/rclone.conf"
    PATH="${TEST_TMP}/datebin" run upload_site_rclone \
        "${TEST_TMP}/rclone.conf" sz /site c 10
    [[ "$output" == "${TS} upload failure rclone not found on PATH" ]]
    make_rclone_stub
    run upload_site_rclone "${TEST_TMP}/missing.conf" sz /site c 10
    local want="${TS} upload failure rclone config not readable:"
    want+=" ${TEST_TMP}/missing.conf"
    [[ "$output" == "${want}" ]]
}

@test "an unknown transport is one failure line naming it" {
    stub_halves_for_transport
    run upload_site "${TEST_TMP}/p.hdr" "${TEST_TMP}/s.hdr" host \
        pz sz /site c 7 ftp "${TEST_TMP}/r.conf" 5
    [[ "$output" == "${TS} upload failure unknown site transport: ftp" ]]
}

@test "upload lines carry no ESC byte, zone or host in any failure" {
    make_curl_stub
    local all=""
    STUB_CODE=500 run _upload_dir hdr secrethost secretzone \
        "${TEST_TMP}/local" rdir 0 0 7
    all+="${output}"
    STUB_CODE=200 STUB_BODY='[]' run _upload_dir hdr secrethost \
        secretzone "${TEST_TMP}/local" rdir 0 0 7
    [[ "${output}" == *"upload info rdir: put 0"* ||
        "${output}" == *"upload info rdir: put 2"* ]]
    all+="${output}"
    STUB_CODE=500 run _bunny_rm hdr secrethost secretzone rp 7
    all+="${output}"
    STUB_CODE=500 run _bunny_put hdr secrethost secretzone rp \
        "${TEST_TMP}/local/a.jpg" 7
    all+="${output}"
    run upload_site "${TEST_TMP}/missing.hdr" "${TEST_TMP}/s.hdr" \
        secrethost secretpics secretzone /site c 7 curl \
        "${TEST_TMP}/r.conf" 5
    all+="${output}"
    [[ -n "${all}" ]]
    [[ "${all}" != *$'\033'* ]]
    [[ "${all}" != *"secrethost"* ]]
    [[ "${all}" != *"secretzone"* ]]
    [[ "${all}" != *"secretpics"* ]]
}
