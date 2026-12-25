#!/usr/bin/env bats
# Tests for the OpenTofu wrapper. Fake pass and tofu commands come
# first on PATH, so no real secret, state or network is involved.
# The fake tofu records its arguments and the variables it was given.
#
# Author: Marcus Grant
# Created: 2026-12-25
# License: AGPL-3.0-or-later

KEY="fake-api-key"
PHRASE="fake-passphrase-0123"
PZ_ID="4242"
PZ_NAME="fake-pull-zone"
PERSONAL="fake-personal-zone"

setup() {
    TEST_TMP="$(mktemp -d)"
    export TEST_TMP
    STUB_DIR="${TEST_TMP}/stub"
    export STUB_DIR
    ROOT="${TEST_TMP}/root"
    STORE="${TEST_TMP}/store"
    PLAN="${STORE}/marcustack.tfplan"
    mkdir -p "${TEST_TMP}/bin" "${ROOT}" "${STUB_DIR}/pass"
    # A real pass reached by mistake finds an empty store.
    export PASSWORD_STORE_DIR="${TEST_TMP}/no-store"
    cat >"${TEST_TMP}/bin/pass" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${STUB_DIR}/pass-calls"
cat "${STUB_DIR}/pass/${2//\//_}" 2>/dev/null
STUB
    cat >"${TEST_TMP}/bin/tofu" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${STUB_DIR}/calls"
printf '%s\n' "$2 ${BUNNYNET_API_KEY-unset}" >>"${STUB_DIR}/keys"
printf '%s\n' "${TF_ENCRYPTION-unset}" >"${STUB_DIR}/enc"
printf '%s\n' "$2 ${TF_VAR_site_pullzone_id-unset}" \
    "$2 ${TF_VAR_site_pullzone_name-unset}" \
    "$2 ${TF_VAR_personal_zone_name-unset}" >>"${STUB_DIR}/vars"
compgen -e | grep -E '^TF_(LOG|CLI_ARGS)' >>"${STUB_DIR}/stray"
if [[ "$2" == "show" ]]; then
    cat "${STUB_DIR}/plan.json"
fi
if [[ "$2" == "plan" && ! -e "${STUB_DIR}/fail-plan" ]]; then
    : >"${4#-out=}"
fi
[[ ! -e "${STUB_DIR}/fail-$2" ]]
STUB
    chmod +x "${TEST_TMP}/bin/"*
    PATH="${TEST_TMP}/bin:${PATH}"
    entry dev/api/bunny.net/api-key "${KEY}"
    entry dev/marcustack/tofu-state-passphrase "${PHRASE}"
    CONF="${TEST_TMP}/config.toml"
    tofu_config "${PZ_ID}" "${PZ_NAME}" "${PERSONAL}"
    source scripts/lib/config.sh
    source scripts/lib/tofu.sh
}

teardown() {
    rm -rf "${TEST_TMP}"
}

# Store lines under one fake pass entry.
# Args: entry line...
entry() {
    local file="${STUB_DIR}/pass/${1//\//_}"
    shift
    printf '%s\n' "$@" >"${file}"
}

# Write a config with the three [tofu] keys.
# Args: pullzone_id pullzone_name personal_zone_name.
tofu_config() {
    printf '[tofu]\nsite_pullzone_id = %s\nsite_pullzone_name = "%s"\n' \
        "$1" "$2" >"${CONF}"
    printf 'personal_zone_name = "%s"\n' "$3" >>"${CONF}"
}

# Save a plan whose resources have the given action lists.
# Args: json_action_list...
saved_plan() {
    mkdir -p "${STORE}"
    : >"${PLAN}"
    printf '%s\n' "$@" | jq -s '{format_version: "1.2",
        resource_changes: map({address: "secret_name.x",
            change: {actions: .}})}' >"${STUB_DIR}/plan.json"
}

# Exit 0 when tofu was never asked to apply.
not_applied() {
    ! grep -q ' apply ' "${STUB_DIR}/calls" 2>/dev/null
}

# --- what tofu is given ---

@test "init puts the state in the store and gets no API key" {
    run tofu_run init "${ROOT}" "${STORE}"
    [[ "$status" -eq 0 ]]
    run cat "${STUB_DIR}/calls"
    [[ "$output" == "-chdir=${ROOT} init -input=false"* ]]
    [[ "$output" == *"-backend-config=path=${STORE}/marcustack.tfstate" ]]
    [[ "$(cat "${STUB_DIR}/keys")" == "init unset" ]]
}

@test "plan saves the plan in the store and gets the API key" {
    run tofu_run plan "${ROOT}" "${STORE}" "${CONF}"
    [[ "$status" -eq 0 ]]
    [[ "$(cat "${STUB_DIR}/calls")" == \
        "-chdir=${ROOT} plan -input=false -out=${PLAN}" ]]
    [[ "$(cat "${STUB_DIR}/keys")" == "plan ${KEY}" ]]
}

@test "apply takes the saved plan only and then removes it" {
    saved_plan '["create"]' '["no-op"]' '["update"]'
    run tofu_run apply "${ROOT}" "${STORE}"
    [[ "$status" -eq 0 ]]
    [[ "$(tail -n1 "${STUB_DIR}/calls")" == \
        "-chdir=${ROOT} apply -input=false ${PLAN}" ]]
    [[ "$(cat "${STUB_DIR}/keys")" == "show unset"$'\n'"apply ${KEY}" ]]
    [[ ! -e "${PLAN}" ]]
}

@test "the passphrase arrives as encryption settings" {
    run tofu_run init "${ROOT}" "${STORE}"
    [[ "$(jq -r .key_provider.pbkdf2.state.passphrase \
        "${STUB_DIR}/enc")" == "${PHRASE}" ]]
}

@test "template marks and quotes in the passphrase are escaped" {
    # shellcheck disable=SC2016 # the text is literal on purpose.
    entry dev/marcustack/tofu-state-passphrase 'a${b}"c%{d}\e-0123456'
    run tofu_run init "${ROOT}" "${STORE}"
    # shellcheck disable=SC2016 # the text is literal on purpose.
    [[ "$(jq -r .key_provider.pbkdf2.state.passphrase \
        "${STUB_DIR}/enc")" == 'a$${b}"c%%{d}\e-0123456' ]]
}

@test "only the first line of a pass entry is used" {
    entry dev/api/bunny.net/api-key "${KEY}" "user: someone"
    entry dev/marcustack/tofu-state-passphrase "${PHRASE}" "note: x"
    run tofu_run plan "${ROOT}" "${STORE}" "${CONF}"
    [[ "$(cat "${STUB_DIR}/keys")" == "plan ${KEY}" ]]
    [[ "$(jq -r .key_provider.pbkdf2.state.passphrase \
        "${STUB_DIR}/enc")" == "${PHRASE}" ]]
}

@test "log and extra-argument variables never reach tofu" {
    saved_plan '["create"]'
    export TF_LOG=TRACE TF_LOG_PROVIDER=DEBUG TF_LOG_PATH=/dev/null
    export TF_CLI_ARGS=-destroy TF_CLI_ARGS_plan=-destroy
    run tofu_run plan "${ROOT}" "${STORE}" "${CONF}"
    run tofu_run apply "${ROOT}" "${STORE}"
    [[ "$(wc -l <"${STUB_DIR}/calls")" -eq 3 ]]
    [[ ! -s "${STUB_DIR}/stray" ]]
}

@test "files in the store are private to the user" {
    run tofu_run plan "${ROOT}" "${STORE}" "${CONF}"
    [[ "$(stat -c %a "${STORE}")" == "700" ]]
    [[ "$(stat -c %a "${PLAN}")" == "600" ]]
}

@test "plan gets the zones from config and init does not" {
    run tofu_run init "${ROOT}" "${STORE}" "${CONF}"
    run tofu_run plan "${ROOT}" "${STORE}" "${CONF}"
    [[ "$status" -eq 0 ]]
    run cat "${STUB_DIR}/vars"
    [[ "${lines[0]}" == "init unset" ]]
    [[ "${lines[1]}" == "init unset" ]]
    [[ "${lines[2]}" == "init unset" ]]
    [[ "${lines[3]}" == "plan ${PZ_ID}" ]]
    [[ "${lines[4]}" == "plan ${PZ_NAME}" ]]
    [[ "${lines[5]}" == "plan ${PERSONAL}" ]]
}

@test "a missing or malformed [tofu] key stops before pass" {
    local id name
    for id in '""' '"abc"' '0' '"12;x"'; do
        tofu_config "${id}" "${PZ_NAME}" "${PERSONAL}"
        run tofu_run plan "${ROOT}" "${STORE}" "${CONF}"
        [[ "$status" -eq 1 ]]
        [[ "$output" == *"site_pullzone_id must be a number"* ]]
    done
    for name in "" "abc" "Secret-Zone" "secret_zone"; do
        tofu_config "${PZ_ID}" "${PZ_NAME}" "${name}"
        run tofu_run plan "${ROOT}" "${STORE}" "${CONF}"
        [[ "$status" -eq 1 ]]
        [[ "$output" == *"personal_zone_name must be"* ]]
        [[ "${output,,}" != *"secret"* ]]
    done
    tofu_config "${PZ_ID}" "secret.b-cdn.net" "${PERSONAL}"
    run tofu_run plan "${ROOT}" "${STORE}" "${CONF}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"site_pullzone_name must be"* ]]
    [[ "$output" != *"secret"* ]]
    run tofu_run plan "${ROOT}" "${STORE}" "${TEST_TMP}/absent.toml"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"config file not found"* ]]
    [[ ! -e "${STUB_DIR}/pass-calls" && ! -e "${STUB_DIR}/calls" ]]
}

# --- no deletes ---

@test "destroy is not an action and never reaches pass or tofu" {
    run tofu_run destroy "${ROOT}" "${STORE}"
    [[ "$status" -eq 2 ]]
    [[ ! -e "${STUB_DIR}/calls" && ! -e "${STUB_DIR}/pass-calls" ]]
}

@test "apply refuses a plan that deletes, giving only the count" {
    saved_plan '["create"]' '["delete"]' '["delete"]'
    run tofu_run apply "${ROOT}" "${STORE}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == \
        "tofu: refusing: the plan would delete 2 resource(s)" ]]
    not_applied
}

@test "apply refuses a replacement in either order" {
    local actions
    for actions in '["delete","create"]' '["create","delete"]'; do
        saved_plan "${actions}"
        run tofu_run apply "${ROOT}" "${STORE}"
        [[ "$status" -eq 1 ]]
        [[ "$output" == *"would delete 1 resource(s)" ]]
    done
    not_applied
}

@test "apply refuses a plan it cannot check" {
    local text
    for text in '' 'not json' '{}' '{"format_version":"2.0"}'; do
        saved_plan '["create"]'
        printf '%s' "${text}" >"${STUB_DIR}/plan.json"
        run tofu_run apply "${ROOT}" "${STORE}"
        [[ "$status" -eq 1 ]]
        [[ "$output" == *"cannot check the saved plan"* ]]
    done
    saved_plan '["create"]'
    touch "${STUB_DIR}/fail-show"
    run bash -c 'set -euo pipefail; source scripts/lib/tofu.sh
        tofu_run apply "$1" "$2"' _ "${ROOT}" "${STORE}"
    [[ "$status" -eq 1 ]]
    not_applied
}

# --- failures ---

@test "apply without a saved plan says to plan first" {
    run tofu_run apply "${ROOT}" "${STORE}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"just tofu-plan"* ]]
    [[ ! -e "${STUB_DIR}/calls" && ! -e "${STUB_DIR}/pass-calls" ]]
}

@test "a failed plan leaves no older plan to apply" {
    saved_plan '["create"]'
    touch "${STUB_DIR}/fail-plan"
    run tofu_run plan "${ROOT}" "${STORE}" "${CONF}"
    [[ "$status" -ne 0 ]]
    [[ ! -e "${PLAN}" ]]
}

@test "a failed apply is reported and keeps the plan" {
    saved_plan '["create"]'
    touch "${STUB_DIR}/fail-apply"
    run tofu_run apply "${ROOT}" "${STORE}"
    [[ "$status" -ne 0 ]]
    [[ -e "${PLAN}" ]]
}

@test "a missing or empty pass entry stops before tofu" {
    local name
    for name in dev/api/bunny.net/api-key \
        dev/marcustack/tofu-state-passphrase; do
        entry "${name}" "" "second line"
        run tofu_run plan "${ROOT}" "${STORE}" "${CONF}"
        [[ "$status" -eq 1 ]]
        [[ "$output" == *"first line of ${name} is empty"* ]]
        rm "${STUB_DIR}/pass/${name//\//_}"
        run tofu_run plan "${ROOT}" "${STORE}" "${CONF}"
        [[ "$status" -eq 1 ]]
        [[ "$output" == *"pass could not show ${name}"* ]]
        entry "${name}" "${PHRASE}"
    done
    [[ ! -e "${STUB_DIR}/calls" ]]
}

@test "a passphrase that is too short stops before tofu" {
    entry dev/marcustack/tofu-state-passphrase "only-15-chars-x"
    run tofu_run init "${ROOT}" "${STORE}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"needs 16 characters or more"* ]]
    [[ ! -e "${STUB_DIR}/calls" ]]
}

@test "a missing tofu directory stops before pass" {
    run tofu_run plan "${TEST_TMP}/absent" "${STORE}" "${CONF}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"directory not found"* ]]
    [[ ! -e "${STUB_DIR}/pass-calls" ]]
}

@test "tofu.sh needs exactly one argument" {
    run bash scripts/tofu.sh
    [[ "$status" -eq 2 ]]
    run bash scripts/tofu.sh plan -destroy
    [[ "$status" -eq 2 ]]
    [[ ! -e "${STUB_DIR}/calls" ]]
}

# --- no leaks ---

@test "no secret is printed or passed as an argument" {
    local all="" action
    saved_plan '["create"]'
    for action in init plan apply; do
        run tofu_run "${action}" "${ROOT}" "${STORE}" "${CONF}"
        all+="${output}"$'\n'
    done
    saved_plan '["delete"]'
    run tofu_run apply "${ROOT}" "${STORE}"
    all+="${output}"$'\n'
    all+="$(cat "${STUB_DIR}/calls" "${STUB_DIR}/pass-calls")"
    [[ "${all}" != *"${KEY}"* ]]
    [[ "${all}" != *"${PHRASE}"* ]]
    [[ "${all}" != *"secret_name"* ]]
    [[ "${all}" != *"${PZ_ID}"* && "${all}" != *"${PZ_NAME}"* ]]
    [[ "${all}" != *"${PERSONAL}"* ]]
}
