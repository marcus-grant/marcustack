#!/usr/bin/env bash
# One emit function and two renderers for marcustack's own lines.
# Every line goes to stderr, so whether fd 2 is a terminal picks the
# renderer: terminal (aligned, coloured) or log (timestamped, plain).
#
# Author: Marcus Grant
# Created: 2026-12-03
# License: AGPL-3.0-or-later

# Load guard: a second source must not reset the chosen renderer.
[[ -z "${_OUTPUT_LOADED:-}" ]] || return 0
_OUTPUT_LOADED=1

# Width of the stage column in terminal mode: the longest stage name
# pipeline.sh runs today, normpic-original.
OUTPUT_STAGE_WIDTH=16

# Chosen renderer, "terminal" or "log". Later callers read it.
OUTPUT_MODE=log
# 1 when the terminal renderer colours the status, else 0.
OUTPUT_COLOR=0

_OUTPUT_RESET=""
declare -gA _OUTPUT_PAINT=()

# Choose the renderer once. Exits 0.
# Args: is_tty (1 when fd 2 is a terminal), no_color (1 to disable
# colour, default 0). NO_COLOR set and non-empty also disables it.
# Colour is also off when tput cannot supply it. Colour never changes
# the mode.
output_init() {
    local is_tty="${1:-0}" no_color="${2:-0}"
    OUTPUT_MODE=log
    OUTPUT_COLOR=0
    _OUTPUT_RESET=""
    _OUTPUT_PAINT=()
    [[ "${is_tty}" == "1" ]] || return 0
    OUTPUT_MODE=terminal
    [[ "${no_color}" == "1" || -n "${NO_COLOR:-}" ]] && return 0
    local probe
    probe="$(tput setaf 0 2>/dev/null)" || return 0
    [[ -n "${probe}" ]] || return 0
    local reset
    reset="$(tput sgr0 2>/dev/null)" || return 0
    _OUTPUT_RESET="${reset}"
    _OUTPUT_PAINT[start]="$(tput setaf 6)"
    _OUTPUT_PAINT[success]="$(tput setaf 2)"
    _OUTPUT_PAINT[failure]="$(tput setaf 1)"
    _OUTPUT_PAINT[skip]="$(tput setaf 3)"
    OUTPUT_COLOR=1
}

# Print one event to stderr in the chosen renderer. Exits 0.
# Args: stage, status (start, success, failure, skip, info), detail.
# Remaining arguments are joined into the detail with spaces.
output_emit() {
    local stage="$1" status="$2"
    shift 2
    local detail="$*" sep=" "
    [[ -n "${detail}" ]] || sep=""
    if [[ "${OUTPUT_MODE}" == "log" ]]; then
        printf '%s %s %s%s%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
            "${stage}" "${status}" "${sep}" "${detail}" >&2
        return 0
    fi
    local paint="" reset=""
    if [[ "${OUTPUT_COLOR}" == "1" && -n "${_OUTPUT_PAINT[${status}]:-}" ]]; then
        paint="${_OUTPUT_PAINT[${status}]}"
        reset="${_OUTPUT_RESET}"
    fi
    printf '%-*s %s%s%s%s%s\n' "${OUTPUT_STAGE_WIDTH}" "${stage}" \
        "${paint}" "${status}" "${reset}" "${sep}" "${detail}" >&2
}
