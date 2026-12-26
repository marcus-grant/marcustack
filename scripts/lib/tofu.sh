#!/usr/bin/env bash
# scripts/lib/tofu.sh
# Runs OpenTofu on the tofu/ directory with secrets read from pass.
# Only init, plan and apply exist here. Apply takes nothing but the
# saved plan, and refuses one that would delete anything.
# Secrets reach the tofu process through its environment only: never
# an argument, a file, or a line of output.
# Uses _cfg_get from config.sh, which must be sourced first.
#
# Author: Marcus Grant
# Created: 2026-12-25
# License: AGPL-3.0-or-later

# The two pass entries. Only the first line of each is used.
TOFU_PASS_API_KEY="dev/api/bunny.net/api-key"
TOFU_PASS_STATE="dev/marcustack/tofu-state-passphrase"

# OpenTofu's minimum passphrase length for state encryption.
TOFU_PASSPHRASE_MIN=16

# Print one problem on stderr.
_tofu_bad() {
    printf 'tofu: %s\n' "$*" >&2
}

# Set TOFU_SECRET to the first line of a pass entry.
# Exits 1 naming the entry when pass fails or that line is empty.
# Args: entry.
_tofu_secret() {
    local out
    TOFU_SECRET=""
    if ! out="$(pass show "$1")"; then
        _tofu_bad "pass could not show ${1}"
        return 1
    fi
    TOFU_SECRET="${out%%$'\n'*}"
    if [[ -z "${TOFU_SECRET}" ]]; then
        _tofu_bad "the first line of ${1} is empty"
        return 1
    fi
}

# Set TOFU_ENC to the encryption settings that carry the passphrase.
# The rest of the settings, which enforce encryption, are in tofu/.
# The passphrase goes to jq on stdin, never as an argument.
# "${" and "%{" are doubled because OpenTofu expands them in strings.
_tofu_encryption() {
    _tofu_secret "${TOFU_PASS_STATE}" || return 1
    if [[ "${#TOFU_SECRET}" -lt "${TOFU_PASSPHRASE_MIN}" ]]; then
        _tofu_bad "the state passphrase needs ${TOFU_PASSPHRASE_MIN}" \
            "characters or more"
        return 1
    fi
    TOFU_ENC="$(printf '%s' "${TOFU_SECRET}" | jq -Rsc '
        gsub("\\$\\{"; "$${") | gsub("%\\{"; "%%{")
        | {key_provider: {pbkdf2: {state: {passphrase: .}}}}')"
}

# Set TOFU_PULLZONE_ID, TOFU_PULLZONE_NAME and TOFU_PERSONAL_ZONE from
# the [tofu] table.
# They stay out of the repository, so only the key is ever printed.
# Exits 1 naming the key when one is missing or malformed.
# Args: config_file.
_tofu_config() {
    TOFU_PULLZONE_ID="" TOFU_PULLZONE_NAME="" TOFU_PERSONAL_ZONE=""
    if [[ ! -f "$1" ]]; then
        _tofu_bad "config file not found: $1"
        return 1
    fi
    TOFU_PULLZONE_ID="$(_cfg_get "$1" tofu site_pullzone_id)"
    TOFU_PULLZONE_NAME="$(_cfg_get "$1" tofu site_pullzone_name)"
    TOFU_PERSONAL_ZONE="$(_cfg_get "$1" tofu personal_zone_name)"
    if [[ ! "${TOFU_PULLZONE_ID}" =~ ^[1-9][0-9]*$ ]]; then
        _tofu_bad "config [tofu] site_pullzone_id must be a number"
        return 1
    fi
    if [[ ! "${TOFU_PULLZONE_NAME}" =~ ^[A-Za-z0-9-]+$ ]]; then
        _tofu_bad "config [tofu] site_pullzone_name must be a pull zone" \
            "name: letters, digits and dashes"
        return 1
    fi
    if [[ ! "${TOFU_PERSONAL_ZONE}" =~ ^[a-z0-9-]{4,}$ ]]; then
        _tofu_bad "config [tofu] personal_zone_name must be 4 or more" \
            "lower case letters, digits and dashes"
        return 1
    fi
}

# Run tofu in a directory with the secrets in its environment.
# Every TF_LOG* and TF_CLI_ARGS* variable is dropped first: the logs
# can hold secrets, and the arguments can turn a plan into a destroy.
# An empty api_key means the command does not need one.
# Args: dir api_key tofu_args...
_tofu_exec() (
    local dir="$1" key="$2"
    shift 2
    unset "${!TF_LOG@}" "${!TF_CLI_ARGS@}" BUNNYNET_API_KEY
    if [[ -n "${key}" ]]; then
        export BUNNYNET_API_KEY="${key}"
    fi
    TF_ENCRYPTION="${TOFU_ENC}" exec tofu -chdir="${dir}" "$@"
)

# Print how many resources a saved plan would delete. A replacement
# counts, since it is a delete and a create.
# Exits 1 when the plan cannot be read or is not in the known format.
# Args: dir plan_file.
_tofu_deletes() {
    _tofu_exec "$1" "" show -json "$2" 2>/dev/null | jq -er '
        if (.format_version | type) == "string"
            and (.format_version | startswith("1."))
        then [.resource_changes[]?
            | select(.change.actions | index("delete"))] | length
        else error("unknown plan format") end' 2>/dev/null
}

# Run one action: init, plan or apply.
# State and the saved plan live in store_dir, outside the repository.
# Args: action dir store_dir config_file.
tofu_run() {
    local action="${1:-}" dir="${2:-}" store="${3:-}" config="${4:-}"
    local state="${store}/marcustack.tfstate"
    local plan="${store}/marcustack.tfplan"
    local tool deletes

    case "${action}" in
    init | plan | apply) ;;
    *)
        _tofu_bad "unknown action; use init, plan or apply"
        return 2
        ;;
    esac
    for tool in tofu pass jq; do
        if ! command -v "${tool}" >/dev/null 2>&1; then
            _tofu_bad "${tool} not found"
            return 1
        fi
    done
    if [[ ! -d "${dir}" ]]; then
        _tofu_bad "directory not found: ${dir}"
        return 1
    fi
    if [[ "${action}" == "apply" && ! -f "${plan}" ]]; then
        _tofu_bad "no saved plan; run just tofu-plan first"
        return 1
    fi

    if [[ "${action}" == "plan" ]]; then
        _tofu_config "${config}" || return 1
    fi

    umask 077
    mkdir -p "${store}"
    _tofu_encryption || return 1

    if [[ "${action}" == "init" ]]; then
        _tofu_exec "${dir}" "" init -input=false \
            -backend-config="path=${state}"
        return
    fi

    if [[ "${action}" == "plan" ]]; then
        rm -f "${plan}"
        _tofu_secret "${TOFU_PASS_API_KEY}" || return 1
        TF_VAR_site_pullzone_id="${TOFU_PULLZONE_ID}" \
            TF_VAR_site_pullzone_name="${TOFU_PULLZONE_NAME}" \
            TF_VAR_personal_zone_name="${TOFU_PERSONAL_ZONE}" \
            _tofu_exec "${dir}" "${TOFU_SECRET}" plan -input=false \
            -out="${plan}" || return
        echo "Read the plan above. To apply exactly that: just tofu-apply"
        return
    fi

    if ! deletes="$(_tofu_deletes "${dir}" "${plan}")"; then
        _tofu_bad "cannot check the saved plan for deletes; not applying"
        return 1
    fi
    if [[ "${deletes}" != "0" ]]; then
        _tofu_bad "refusing: the plan would delete ${deletes} resource(s)"
        return 1
    fi
    _tofu_secret "${TOFU_PASS_API_KEY}" || return 1
    _tofu_exec "${dir}" "${TOFU_SECRET}" apply -input=false "${plan}" ||
        return
    rm -f "${plan}"
}
