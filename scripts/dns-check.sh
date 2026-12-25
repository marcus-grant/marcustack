#!/usr/bin/env bash
# Read-only check that one nameserver serves every DNS record in
# tofu/dns-record.json. Runs by hand; the deploy does not call it.
#
# Author: Marcus Grant
# Created: 2026-12-25
# License: AGPL-3.0-or-later
set -euo pipefail

if [[ "$#" -ne 1 ]]; then
    echo "usage: dns-check.sh NAMESERVER" >&2
    exit 2
fi

REPO_ROOT="$(git rev-parse --show-toplevel)"
source "${REPO_ROOT}/scripts/lib/dns.sh"

dns_check "${REPO_ROOT}/tofu/dns-record.json" "$1"
