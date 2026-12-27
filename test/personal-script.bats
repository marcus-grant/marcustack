#!/usr/bin/env bats
# Tests for scripts/personal.sh, run whole. Fake node, npm, npx, uv and
# rclone come first on PATH. Real git clones local repositories, which
# stand in for the two GitHub addresses through url.LOCAL.insteadOf, and
# any other protocol is refused, so nothing reaches the network.
# The config directory is temporary too, so no real rclone.conf is used.
#
# Author: Marcus Grant
# Created: 2026-12-27
# License: AGPL-3.0-or-later

SITE_URL="https://github.com/marcus-grant/personal-site.git"
CONTENT_URL="https://github.com/marcus-grant/personal-site-content.git"

setup() {
    TEST_TMP="$(mktemp -d)"
    REPO_ROOT="$(git rev-parse --show-toplevel)"
    export HOME="${TEST_TMP}/home"
    export XDG_CACHE_HOME="${TEST_TMP}/cache"
    export XDG_CONFIG_HOME="${TEST_TMP}/config"
    export MARCUSTACK_CONFIG="${TEST_TMP}/config.toml"
    RCLONE_CONF="${XDG_CONFIG_HOME}/marcustack/gallery/rclone.conf"
    mkdir -p "${HOME}" "${RCLONE_CONF%/*}"
    : >"${RCLONE_CONF}"
    export GIT_CONFIG_GLOBAL=/dev/null
    export GIT_CONFIG_NOSYSTEM=1
    export GIT_ALLOW_PROTOCOL=file
    export GIT_AUTHOR_NAME="Test Author"
    export GIT_AUTHOR_EMAIL="author@example.invalid"
    export GIT_COMMITTER_NAME="Test Author"
    export GIT_COMMITTER_EMAIL="author@example.invalid"
    SITE_SHA="$(make_repo "${TEST_TMP}/upstream/site")"
    CONTENT_SHA="$(make_repo "${TEST_TMP}/upstream/content")"
    export GIT_CONFIG_COUNT=2
    export GIT_CONFIG_KEY_0="url.${TEST_TMP}/upstream/site.insteadOf"
    export GIT_CONFIG_VALUE_0="${SITE_URL}"
    export GIT_CONFIG_KEY_1="url.${TEST_TMP}/upstream/content.insteadOf"
    export GIT_CONFIG_VALUE_1="${CONTENT_URL}"
    write_config main
    make_fakes
    RUNS_BEFORE="$(ls "${REPO_ROOT}/runs" 2>/dev/null || true)"
}

# Remove the run directories this test created, and only those.
teardown() {
    local run
    for run in "${REPO_ROOT}"/runs/*/; do
        [[ -f "${run}site-checkout.status" ]] || continue
        grep -qxF -- "$(basename "${run}")" <<<"${RUNS_BEFORE}" && continue
        rm -rf "${run}"
    done
    rm -rf "${TEST_TMP}"
}

# Make a repository at DIR with one commit on main; print its ID.
make_repo() {
    git init -q -b main "$1"
    printf '%s\n' "${1##*/}" >"$1/README"
    git -C "$1" add README
    git -C "$1" commit -q -m one
    git -C "$1" rev-parse HEAD
}

# Write the config, with SITE_REF as personal-site's ref.
write_config() {
    cat >"${MARCUSTACK_CONFIG}" <<EOF
[source]
expected_count = 3

[output]
collection_name = "wedding"

[personal]
site_ref = "$1"
content_ref = "main"
gallery_title = "Wedding"
EOF
}

# Add the deploy keys to the config, with invented zones.
add_deploy_config() {
    cat >>"${MARCUSTACK_CONFIG}" <<EOF

[tofu]
personal_zone_name = "secret-own"

[deploy]
pics_zone = "secret-pics"
site_zone = "secret-gallery"
EOF
}

# Assert that the last run exited 1 before any checkout or rclone call.
assert_stopped_early() {
    [[ "$status" -eq 1 ]]
    [[ ! -e "${XDG_CACHE_HOME}/marcustack" ]]
    [[ ! -s "${FAKE_LOG}" ]]
}

# Assert that the last run exited 2 with the usage, reading no config.
# The caller removes the config, so reading it would print an error.
assert_usage() {
    [[ "$status" -eq 2 ]]
    [[ "$output" == "usage: personal.sh build|dry-run|deploy" ]]
}

# Write fake node, npm, npx, uv and rclone first on PATH. Each logs its
# name, directory, arguments and the two build variables. npx writes a
# valid _site where it runs; FAKE_NO_GALLERY leaves out the gallery page.
# rclone prints its last argument, which holds the zone name, and exits
# with FAKE_RCLONE_STATUS.
make_fakes() {
    local bin="${TEST_TMP}/fake-bin" tool
    export FAKE_LOG="${TEST_TMP}/fake.log"
    mkdir -p "${bin}"
    : >"${FAKE_LOG}"
    cat >"${bin}/fake" <<'FAKE'
#!/usr/bin/env bash
name="${0##*/}"
printf '%s|%s|%s|%s|%s\n' "${name}" "${PWD}" "$*" \
    "${CONTENT_PATH:-}" "${GALLERY_INDEX_PATH:-}" >>"${FAKE_LOG}"
case "${name}" in
node) printf 'v22.13.0\n' ;;
npx)
    mkdir -p _site/css _site/gallery
    printf '<link rel="stylesheet" href="/css/site-abc123.css">\n' \
        >_site/index.html
    printf 'body {}\n' >_site/css/site-abc123.css
    if [[ -z "${FAKE_NO_GALLERY:-}" ]]; then
        printf '<a href="https://marcusgrant.se/gallery/wedding/">W</a>\n' \
            >_site/gallery/index.html
    fi
    ;;
rclone)
    printf 'INFO  : %s: done\n' "${@: -1}"
    exit "${FAKE_RCLONE_STATUS:-0}"
    ;;
esac
exit 0
FAKE
    for tool in node npm npx uv rclone; do
        cp "${bin}/fake" "${bin}/${tool}"
        chmod +x "${bin}/${tool}"
    done
    export PATH="${bin}:${PATH}"
    hash -r
}

@test "personal.sh builds the site and reports its real path" {
    local cache="${XDG_CACHE_HOME}/marcustack" real starts npx i
    local header="personal info personal-site main ${SITE_SHA:0:12},"
    header+=" content main ${CONTENT_SHA:0:12}"
    local order="site-checkout content-checkout gallery-index"
    order+=" personal-build personal-verify "
    local head="npx|${cache}/personal-site|--no-install @11ty/eleventy|"
    head+="${cache}/personal-site-content|${REPO_ROOT}/runs/"
    run bash "${REPO_ROOT}/scripts/personal.sh" build
    [[ "$status" -eq 0 ]]
    for i in "${!lines[@]}"; do
        [[ "${lines[i]}" == *" gallery-index success "* ]] && break
    done
    [[ "${lines[i + 1]}" == *" ${header}" ]]
    starts="$(awk '$3 == "start" { printf "%s ", $2 }' <<<"$output")"
    [[ "${starts}" == "${order}" ]]
    real="$(cd "${cache}/personal-site/_site" && pwd -P)"
    [[ "${lines[-1]}" == *" personal success built ${real}" ]]
    npx="$(grep '^npx|' "${FAKE_LOG}")"
    [[ "${npx}" == "${head}"*"/gallery-index.json" ]]
}

@test "personal.sh stops before npm when a checkout fails" {
    write_config nosuchbranch
    run bash "${REPO_ROOT}/scripts/personal.sh" build
    [[ "$status" -eq 1 ]]
    [[ "$(grep -c '^npm|' "${FAKE_LOG}")" -eq 0 ]]
}

@test "personal.sh exits 1 when the build leaves no gallery page" {
    export FAKE_NO_GALLERY=1
    run bash "${REPO_ROOT}/scripts/personal.sh" build
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"gallery/index.html"* ]]
}

@test "personal.sh build needs no deploy key and never calls rclone" {
    rm "${RCLONE_CONF}"
    run bash "${REPO_ROOT}/scripts/personal.sh" build
    [[ "$status" -eq 0 ]]
    [[ "$(grep -c '^npx|' "${FAKE_LOG}")" -eq 1 ]]
    [[ "$(grep -c '^rclone|' "${FAKE_LOG}")" -eq 0 ]]
}

@test "personal.sh dry-run passes --dry-run on every rclone call" {
    add_deploy_config
    run bash "${REPO_ROOT}/scripts/personal.sh" dry-run
    [[ "$status" -eq 0 ]]
    [[ "$(grep -c '^rclone|' "${FAKE_LOG}")" -eq 4 ]]
    [[ "$(grep -c '^rclone|.* --dry-run ' "${FAKE_LOG}")" -eq 4 ]]
    [[ "${lines[-1]}" == \
        *" personal success dry run finished, nothing changed" ]]
}

@test "personal.sh deploy uploads after the verify stage" {
    add_deploy_config
    local verified first
    run bash "${REPO_ROOT}/scripts/personal.sh" deploy
    [[ "$status" -eq 0 ]]
    [[ "$(grep -c '^rclone|' "${FAKE_LOG}")" -eq 4 ]]
    [[ "$(grep -c -- '--dry-run' "${FAKE_LOG}")" -eq 0 ]]
    [[ "$(grep -cF -- " --config ${RCLONE_CONF} " "${FAKE_LOG}")" -eq 4 ]]
    verified="$(grep -n ' personal-verify success ' <<<"$output")"
    first="$(grep -n -m 1 '^INFO  : ' <<<"$output")"
    [[ "${verified%%:*}" -lt "${first%%:*}" ]]
    [[ "$output" == *" personal-upload success "* ]]
    [[ "${lines[-1]}" == *" personal success deployed" ]]
    [[ "$output" != *"secret-"* ]]
}

@test "personal.sh deploy stops before any checkout on a missing key" {
    run bash "${REPO_ROOT}/scripts/personal.sh" deploy
    assert_stopped_early
    [[ "$output" == *"personal_zone_name"* ]]
}

@test "personal.sh deploy stops before any checkout without rclone.conf" {
    add_deploy_config
    rm "${RCLONE_CONF}"
    run bash "${REPO_ROOT}/scripts/personal.sh" deploy
    assert_stopped_early
    [[ "$output" == *"${RCLONE_CONF}"* ]]
}

@test "personal.sh deploy exits 1 when the upload fails" {
    add_deploy_config
    export FAKE_RCLONE_STATUS=3
    run bash "${REPO_ROOT}/scripts/personal.sh" deploy
    [[ "$status" -eq 1 ]]
    [[ "$(grep -c '^rclone|' "${FAKE_LOG}")" -eq 1 ]]
    [[ "$output" == *" personal-upload failure "* ]]
    [[ "$output" != *" personal success "* ]]
}

@test "personal.sh exits 2 without an action" {
    rm "${MARCUSTACK_CONFIG}"
    run bash "${REPO_ROOT}/scripts/personal.sh"
    assert_usage
}

@test "personal.sh exits 2 on an unknown action" {
    rm "${MARCUSTACK_CONFIG}"
    run bash "${REPO_ROOT}/scripts/personal.sh" upload
    assert_usage
}

@test "personal.sh exits 2 on two arguments" {
    rm "${MARCUSTACK_CONFIG}"
    run bash "${REPO_ROOT}/scripts/personal.sh" deploy deploy
    assert_usage
}
