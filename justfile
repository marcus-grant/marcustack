# marcustack: orchestration layer for the personal-site stack.
# See doc/v01.md for the plan and doc/TODO.md for the PR queue.

# Default: list available recipes
default:
    @just --list

# Run the bats test suite
test:
    bats test/

# Run one bats file, e.g. `just t test/verify.bats`
t FILE:
    bats "{{FILE}}"

# Lint shell scripts (extend paths as they appear)
lint:
    shellcheck -x --source-path=. \
      scripts/lib/*.sh \
      scripts/pipeline.sh \
      scripts/edge-check.sh \
      scripts/dns-check.sh \
      scripts/tofu.sh \
      scripts/personal.sh \
      test/*.sh \
      test/*.bats

# Wipe build outputs and run history
clean:
    rm -rf _build/ runs/

# Deploy the gallery pipeline (not yet implemented)
deploy *ARGS:
    MARCUSTACK_UPLOAD=1 bash scripts/pipeline.sh {{ARGS}}

# Run the full pre-commit gate
check: lint test

# Install the pinned normpic release
install-normpic:
    uv tool install --force \
      "git+https://github.com/marcus-grant/normpic@$(grep -A2 '\[normpic\]' "${MARCUSTACK_CONFIG:-${XDG_CONFIG_HOME:-${HOME}/.config}/marcustack/config.toml}" | grep version | cut -d'"' -f2)"

# Check the edge revalidates HTML and caches assets (read-only)
edge-check:
    bash scripts/edge-check.sh

# Check NAMESERVER serves every record in tofu/dns-record.json (read-only)
dns-check NAMESERVER:
    bash scripts/dns-check.sh "{{NAMESERVER}}"

# Prepare OpenTofu: fetch the provider and set the state path
tofu-init:
    bash scripts/tofu.sh init

# Show what OpenTofu would change and save that plan
tofu-plan:
    bash scripts/tofu.sh plan

# Apply the saved plan; refuses one that would delete anything
tofu-apply:
    bash scripts/tofu.sh apply

# Run the gallery pipeline
pipeline *ARGS:
    bash scripts/pipeline.sh {{ARGS}}

# Build personal-site from its configured refs; uploads nothing
personal-build:
    bash scripts/personal.sh build

# Show what a personal-site deploy would change
personal-dry-run:
    bash scripts/personal.sh dry-run

# Build personal-site and upload it
personal-deploy:
    bash scripts/personal.sh deploy
