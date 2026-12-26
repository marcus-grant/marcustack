#!/usr/bin/env bash
# scripts/lib/personal.sh
# Prepares personal-site's source as a clean git checkout of one commit.
# Refuses a folder that is not the top of its own repository, an origin
# other than the one given, and a commit that is not on origin/main.
# Nothing in the folder changes before those checks pass.
#
# Author: Marcus Grant
# Created: 2026-12-26
# License: AGPL-3.0-or-later

# Run git so a login request fails instead of prompting.
# Exits with git's status.
_personal_git() {
    GIT_TERMINAL_PROMPT=0 git "$@"
}

# Leave DIR as a clean checkout of COMMIT from URL, cloning if absent.
# Returns 0, or 1 naming what failed on stderr.
personal_checkout() {
    local dir="$1" url="$2" commit="$3" resolved top origin
    if [[ ! -e "${dir}" ]]; then
        mkdir -p "$(dirname "${dir}")" || return 1
        if ! _personal_git clone -q "${url}" "${dir}"; then
            echo "personal: clone failed: ${url}" >&2
            return 1
        fi
    fi
    if ! resolved="$(cd "${dir}" && pwd -P)"; then
        echo "personal: cannot enter ${dir}" >&2
        return 1
    fi
    top="$(_personal_git -C "${dir}" rev-parse --show-toplevel \
        2>/dev/null)" || top=""
    if [[ "${top}" != "${resolved}" ]]; then
        echo "personal: not the top of its own repository: ${dir}" >&2
        return 1
    fi
    origin="$(_personal_git -C "${dir}" config --get remote.origin.url)" ||
        origin=""
    if [[ "${origin}" != "${url}" ]]; then
        echo "personal: origin of ${dir} is not ${url}" >&2
        return 1
    fi
    if ! _personal_git -C "${dir}" fetch -q origin; then
        echo "personal: fetch failed: ${url}" >&2
        return 1
    fi
    if ! _personal_git -C "${dir}" merge-base --is-ancestor \
        "${commit}" refs/remotes/origin/main 2>/dev/null; then
        echo "personal: commit is not on origin/main: ${commit}" >&2
        return 1
    fi
    if ! _personal_git -C "${dir}" checkout -q --force --detach \
        "${commit}"; then
        echo "personal: checkout failed: ${commit}" >&2
        return 1
    fi
    if ! _personal_git -C "${dir}" clean -q -ffdx; then
        echo "personal: clean failed: ${dir}" >&2
        return 1
    fi
}
