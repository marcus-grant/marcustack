#!/usr/bin/env bash
# scripts/lib/stage.sh
# The marcustack spine. See doc/v01.md "Stage contract" for the design.
# Implements spec 1 only; next increment is PR-001 in doc/TODO.md.
# Sources output.sh, next to it, for output_emit.

# shellcheck source=scripts/lib/output.sh
source "${BASH_SOURCE[0]%/*}/output.sh"

run_stage() {
    local name="$1"
    if [[ -z "${STAGE_RUN_DIR:-}" ]]; then
        echo "STAGE_RUN_DIR is not set" >&2
        return 1
    fi
    if [[ ! -d "${STAGE_RUN_DIR}" ]]; then
        echo "STAGE_RUN_DIR does not exist: ${STAGE_RUN_DIR}" >&2
        return 1
    fi
    shift
    [[ "${1:-}" == "--" ]] && shift
    local start="${SECONDS}" outcome=failure
    output_emit "${name}" start
    if "$@"; then
        outcome=success
    fi
    output_emit "${name}" "${outcome}" "$((SECONDS - start))s"
    echo "${outcome}" >"${STAGE_RUN_DIR}/${name}.status"
    return 0
}

# Exit 1 naming $1 and the run dir if any stage so far failed.
# Returns 0 otherwise, including when no stage has run.
halt_on_failure() {
    if grep -l failure "${STAGE_RUN_DIR}"/*.status >/dev/null 2>&1; then
        output_emit "$1" failure "a stage failed; see ${STAGE_RUN_DIR}"
        exit 1
    fi
}
