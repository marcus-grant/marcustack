#!/usr/bin/env bats
# Tests for the DNS record check. A fake dig first on PATH serves
# canned answers by name and type, so no network is involved.
# Every name is made up and under example.test.
#
# Author: Marcus Grant
# Created: 2026-12-25
# License: AGPL-3.0-or-later

NS="ns1.example.test"

setup() {
    TEST_TMP="$(mktemp -d)"
    export TEST_TMP
    STUB_DIR="${TEST_TMP}/stub"
    export STUB_DIR
    mkdir -p "${STUB_DIR}" "${TEST_TMP}/bin"
    cat >"${TEST_TMP}/bin/dig" <<'STUB'
#!/usr/bin/env bash
printf '<%s>' "$@" >>"${STUB_DIR}/calls"
printf '\n' >>"${STUB_DIR}/calls"
key="${STUB_DIR}/${*: -2:1}_${*: -1}"
if [[ -f "${key}.rc" ]]; then
    cat "${key}.err" >&2
    exit "$(cat "${key}.rc")"
fi
[[ -f "${key}.ans" ]] && cat "${key}.ans"
exit 0
STUB
    chmod +x "${TEST_TMP}/bin/dig"
    PATH="${TEST_TMP}/bin:${PATH}"
    REC="${TEST_TMP}/dns-record.json"
    source scripts/lib/dns.sh
}

teardown() {
    rm -rf "${TEST_TMP}"
}

# Write the record file from stdin.
records() {
    cat >"${REC}"
}

# Serve answer lines for one lookup.
# Args: full_name type line...
answer() {
    local key="${STUB_DIR}/$1_$2"
    shift 2
    printf '%s\n' "$@" >"${key}.ans"
}

# Make one lookup exit RC after printing MSG on stderr.
# Args: full_name type rc msg.
fail_lookup() {
    printf '%s\n' "$3" >"${STUB_DIR}/$1_$2.rc"
    printf '%s\n' "$4" >"${STUB_DIR}/$1_$2.err"
}

# One record of each supported type, with matching answers.
all_types() {
    records <<'JSON'
{
  "zone": "example.test",
  "records": {
    "apex-a": { "name": "", "type": "A", "value": "192.0.2.1" },
    "apex-aaaa": { "name": "", "type": "AAAA", "value": "2001:db8::1" },
    "web": { "name": "www", "type": "CNAME",
             "value": "host.example.net" },
    "mail": { "name": "", "type": "MX", "value": "mx.example.test",
              "priority": 10, "ttl": 300 },
    "spf": { "name": "", "type": "TXT", "value": "v=spf1 -all" },
    "ca": { "name": "", "type": "CAA", "value": "ca.example.test",
            "flags": 0, "tag": "issue" }
  }
}
JSON
    answer example.test A '192.0.2.1'
    answer example.test AAAA '2001:db8::1'
    answer www.example.test CNAME 'host.example.net'
    answer example.test MX '10 mx.example.test'
    answer example.test TXT '"v=spf1 -all"'
    answer example.test CAA '0 issue "ca.example.test"'
}

# --- matching records ---

@test "every supported type passes against matching answers" {
    all_types
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 0 ]]
    [[ "${#lines[@]}" -eq 6 ]]
    [[ "${lines[0]}" == "ok   apex-a A" ]]
    [[ "${lines[1]}" == "ok   apex-aaaa AAAA" ]]
    [[ "${lines[2]}" == "ok   web CNAME" ]]
    [[ "${lines[3]}" == "ok   mail MX" ]]
    [[ "${lines[4]}" == "ok   spf TXT" ]]
    [[ "${lines[5]}" == "ok   ca CAA" ]]
}

@test "dig gets the fixed flags and the apex or NAME.ZONE" {
    all_types
    run dns_check "${REC}" "${NS}"
    local flags="<-r><+short><+time=5><+tries=2><@${NS}>"
    run cat "${STUB_DIR}/calls"
    [[ "${#lines[@]}" -eq 6 ]]
    [[ "${lines[0]}" == "${flags}<example.test><A>" ]]
    [[ "${lines[1]}" == "${flags}<example.test><AAAA>" ]]
    [[ "${lines[2]}" == "${flags}<www.example.test><CNAME>" ]]
    [[ "${lines[3]}" == "${flags}<example.test><MX>" ]]
    [[ "${lines[4]}" == "${flags}<example.test><TXT>" ]]
    [[ "${lines[5]}" == "${flags}<example.test><CAA>" ]]
}

# --- mismatches ---

# One apex A record.
one_a() {
    records <<'JSON'
{
  "zone": "example.test",
  "records": {
    "apex-a": { "name": "", "type": "A", "value": "192.0.2.1" }
  }
}
JSON
}

# Two TXT records on one name.
two_txt() {
    records <<'JSON'
{
  "zone": "example.test",
  "records": {
    "spf": { "name": "", "type": "TXT", "value": "v=spf1 -all" },
    "verify": { "name": "", "type": "TXT", "value": "token=abc123" }
  }
}
JSON
}

@test "a wrong value fails with no match and one unexpected answer" {
    one_a
    answer example.test A '192.0.2.9'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == \
        "FAIL apex-a A: no matching answer, 1 unexpected answer" ]]
}

@test "no answer fails" {
    one_a
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == "FAIL apex-a A: no answer" ]]
}

@test "one extra answer fails" {
    one_a
    answer example.test A '192.0.2.1' '192.0.2.7'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == "FAIL apex-a A: 1 unexpected answer" ]]
}

@test "two extra answers are counted" {
    one_a
    answer example.test A '192.0.2.7' '192.0.2.1' '192.0.2.8'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == "FAIL apex-a A: 2 unexpected answers" ]]
}

@test "two TXT records on one name pass in file order" {
    two_txt
    answer example.test TXT '"v=spf1 -all"' '"token=abc123"'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 0 ]]
    [[ "${lines[0]}" == "ok   spf TXT" ]]
    [[ "${lines[1]}" == "ok   verify TXT" ]]
}

@test "two TXT records on one name pass in reverse order" {
    two_txt
    answer example.test TXT '"token=abc123"' '"v=spf1 -all"'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 0 ]]
    [[ "${lines[0]}" == "ok   spf TXT" ]]
    [[ "${lines[1]}" == "ok   verify TXT" ]]
}

@test "two records on one name and type share one lookup" {
    two_txt
    answer example.test TXT '"v=spf1 -all"' '"token=abc123"'
    run dns_check "${REC}" "${NS}"
    run cat "${STUB_DIR}/calls"
    [[ "${#lines[@]}" -eq 1 ]]
}

@test "an answer line starting with ; is ignored" {
    one_a
    answer example.test A ';; Warning: example.test is odd' '192.0.2.1'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 0 ]]
    [[ "$output" == "ok   apex-a A" ]]
}

@test "a failure does not stop the later checks" {
    all_types
    answer example.test A '192.0.2.9'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 1 ]]
    [[ "${#lines[@]}" -eq 6 ]]
    [[ "${lines[0]}" == "FAIL apex-a A: "* ]]
    [[ "${lines[1]}" == "ok   apex-aaaa AAAA" ]]
    [[ "${lines[5]}" == "ok   ca CAA" ]]
    run cat "${STUB_DIR}/calls"
    [[ "${#lines[@]}" -eq 6 ]]
}

# --- pull zone records ---

# One apex pull zone record. It has no value: Bunny picks the addresses.
one_pullzone() {
    records <<'JSON'
{
  "zone": "example.test",
  "records": { "apex": { "name": "", "type": "PullZone" } }
}
JSON
}

@test "a pull zone record passes on any address and asks for A" {
    one_pullzone
    answer example.test A '192.0.2.44' '192.0.2.45'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 0 ]]
    [[ "$output" == "ok   apex PullZone" ]]
    grep -q '<example.test><A>$' "${STUB_DIR}/calls"
}

@test "a pull zone record with no address fails" {
    one_pullzone
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == "FAIL apex PullZone: no answer" ]]
}

@test "a pull zone record whose lookup fails says so" {
    one_pullzone
    fail_lookup example.test A 9 "dig: no reply from ${NS}"
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == "FAIL apex PullZone: lookup failed (dig exit 9)" ]]
}

# --- normalising ---

# One TXT record at the apex with the value given.
one_txt() {
    jq -n --arg v "$1" \
        '{zone: "example.test",
          records: {note: {name: "", type: "TXT", value: $v}}}' \
        >"${REC}"
}

@test "letter case is ignored for AAAA, CNAME, MX and CAA" {
    records <<'JSON'
{
  "zone": "example.test",
  "records": {
    "v6": { "name": "", "type": "AAAA", "value": "2001:DB8::1" },
    "web": { "name": "www", "type": "CNAME",
             "value": "Host.Example.NET" },
    "mail": { "name": "", "type": "MX", "value": "mx.example.test",
              "priority": 10 },
    "ca": { "name": "", "type": "CAA", "value": "ca.example.test",
            "flags": 0, "tag": "Issue" }
  }
}
JSON
    answer example.test AAAA '2001:db8::1'
    answer www.example.test CNAME 'host.example.net'
    answer example.test MX '10 MX.Example.Test'
    answer example.test CAA '0 issue "CA.EXAMPLE.TEST"'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 0 ]]
    [[ "${#lines[@]}" -eq 4 ]]
}

@test "a trailing dot on a CNAME or MX target is ignored" {
    records <<'JSON'
{
  "zone": "example.test",
  "records": {
    "web": { "name": "www", "type": "CNAME",
             "value": "host.example.net" },
    "mail": { "name": "", "type": "MX", "value": "mx.example.test.",
              "priority": 10 }
  }
}
JSON
    answer www.example.test CNAME 'host.example.net.'
    answer example.test MX '10 mx.example.test'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 0 ]]
    [[ "${lines[0]}" == "ok   web CNAME" ]]
    [[ "${lines[1]}" == "ok   mail MX" ]]
}

@test "a TXT answer split into pieces is joined" {
    one_txt "abcdef"
    answer example.test TXT '"abc" "def"'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 0 ]]
    [[ "$output" == "ok   note TXT" ]]
}

@test "escaped quotes and semicolons in a TXT answer are undone" {
    one_txt 'say "hi"; bye'
    answer example.test TXT '"say \"hi\"\; bye"'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 0 ]]
    [[ "$output" == "ok   note TXT" ]]
}

@test "TXT values that differ only in case fail" {
    one_txt "Token=ABC"
    answer example.test TXT '"token=abc"'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == "FAIL note TXT: no matching answer, 1 unexpected"* ]]
}

# --- lookup failure ---

@test "a failed lookup names only dig's exit status" {
    one_a
    fail_lookup example.test A 9 \
        ";; communications error to ${NS}#53: timed out"
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 1 ]]
    [[ "$output" == "FAIL apex-a A: lookup failed (dig exit 9)" ]]
}

@test "a failed lookup fails every record sharing it" {
    two_txt
    fail_lookup example.test TXT 9 "dig: no reply from ${NS}"
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 1 ]]
    [[ "${lines[0]}" == "FAIL spf TXT: lookup failed (dig exit 9)" ]]
    [[ "${lines[1]}" == "FAIL verify TXT: lookup failed (dig exit 9)" ]]
}

# --- bad input ---

# Rewrite the record file through a jq filter.
# Args: filter.
edit_records() {
    jq "$1" "${REC}" >"${REC}.new"
    mv "${REC}.new" "${REC}"
}

# Exit 0 when dig was never called.
no_lookup() {
    [[ ! -e "${STUB_DIR}/calls" ]]
}

# Run a command with PATH set to one directory only.
# Args: dir command...
with_path() {
    local PATH="$1"
    shift
    "$@"
}

@test "a missing record file fails before any lookup" {
    run dns_check "${TEST_TMP}/absent.json" "${NS}"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"record file not found"* ]]
    no_lookup
}

@test "an invalid JSON record file fails before any lookup" {
    printf '{ "zone": \n' >"${REC}"
    run dns_check "${REC}" "${NS}"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"not valid JSON"* ]]
    no_lookup
}

@test "a record file with no JSON object in it fails" {
    local text
    for text in '' $'\n' '{} {}'; do
        printf '%s' "${text}" >"${REC}"
        run dns_check "${REC}" "${NS}"
        [[ "$status" -ne 0 ]]
        [[ "$output" == *"not valid JSON"* ]]
    done
    no_lookup
}

@test "an empty zone fails before any lookup" {
    all_types
    edit_records '.zone = ""'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"zone is missing or empty"* ]]
    no_lookup
}

@test "a record file with no records fails before any lookup" {
    all_types
    edit_records '.records = {}'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"no records"* ]]
    no_lookup
}

@test "an unsupported type fails naming the label" {
    all_types
    edit_records '.records.odd = {name: "", type: "SRV", value: "x"}'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"record odd: unsupported type"* ]]
    no_lookup
}

@test "a missing required field fails naming the label and field" {
    local case
    for case in apex-a.name apex-a.type apex-a.value \
        mail.priority ca.flags ca.tag; do
        all_types
        edit_records "del(.records[\"${case%%.*}\"][\"${case#*.}\"])"
        rm -f "${STUB_DIR}/calls"
        run dns_check "${REC}" "${NS}"
        [[ "$status" -ne 0 ]]
        [[ "$output" == \
            *"record ${case%%.*}: missing or invalid field ${case#*.}"* ]]
        no_lookup
    done
}

@test "a missing nameserver fails before any lookup" {
    all_types
    run dns_check "${REC}"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"nameserver is required"* ]]
    run dns_check "${REC}" ""
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"nameserver is required"* ]]
    no_lookup
}

@test "a nameserver with other characters fails before any lookup" {
    local ns
    all_types
    for ns in "ns1.example.test;x" "ns1 example.test" "+short" \
        "ns1.example.test/24" "@ns1.example.test"; do
        run dns_check "${REC}" "${ns}"
        [[ "$status" -ne 0 ]]
        [[ "$output" == *"nameserver has characters outside"* ]]
    done
    no_lookup
}

@test "a missing dig fails naming dig" {
    all_types
    mkdir "${TEST_TMP}/only"
    ln -s "$(command -v jq)" "${TEST_TMP}/only/jq"
    run with_path "${TEST_TMP}/only" dns_check "${REC}" "${NS}"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"dig not found"* ]]
}

@test "a missing jq fails naming jq" {
    all_types
    mkdir "${TEST_TMP}/only"
    ln -s "${TEST_TMP}/bin/dig" "${TEST_TMP}/only/dig"
    run with_path "${TEST_TMP}/only" dns_check "${REC}" "${NS}"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"jq not found"* ]]
    no_lookup
}

@test "a label outside A-Z a-z 0-9 _ - fails without printing it" {
    all_types
    edit_records \
        '.records["bad label"] = {name: "", type: "A", value: "x"}'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"label has characters outside"* ]]
    [[ "$output" != *"bad label"* ]]
    no_lookup
}

@test "a name dig could read as an option fails naming the label" {
    all_types
    edit_records '.records.web.name = "-x"'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"record web: invalid name"* ]]
    no_lookup
}

@test "dns-check.sh needs exactly one argument" {
    run bash scripts/dns-check.sh
    [[ "$status" -ne 0 ]]
    [[ "$output" == "usage: "*"NAMESERVER"* ]]
    run bash scripts/dns-check.sh "${NS}" extra
    [[ "$status" -ne 0 ]]
    [[ "$output" == "usage: "*"NAMESERVER"* ]]
    no_lookup
}

# --- the committed record file ---

@test "dns-record.json is valid and holds only names marcustack owns" {
    local file="tofu/dns-record.json"
    [[ "$(jq '.records | length' "${file}")" -gt 0 ]]
    run _dns_validate "${file}" "${NS}"
    [[ "$status" -eq 0 ]]
    run jq -r '.records[].name | select(
        IN("", "www", "_atproto") | not)' "${file}"
    [[ "$status" -eq 0 ]]
    [[ -z "$output" ]]
}

# --- no leaks ---

@test "no run prints the zone, a name, a value or the nameserver" {
    local all="" secret
    all_types
    run dns_check "${REC}" "${NS}"
    all+="${output}"$'\n'
    answer example.test A '192.0.2.9' '192.0.2.1' '192.0.2.7'
    answer www.example.test CNAME 'other.example.net.'
    rm -f "${STUB_DIR}/example.test_TXT.ans"
    fail_lookup example.test CAA 9 "dig: no reply from ${NS}"
    run dns_check "${REC}" "${NS}"
    [[ "$status" -eq 1 ]]
    all+="${output}"$'\n'
    run dns_check "${REC}" "${NS};x"
    all+="${output}"$'\n'
    edit_records '.records.web.type = "SRV" | del(.records.mail.value)'
    run dns_check "${REC}" "${NS}"
    [[ "$status" -ne 0 ]]
    all+="${output}"$'\n'
    for secret in example.test "${NS}" www 192.0.2. 2001:db8 \
        host.example.net other.example.net mx.example.test v=spf1 \
        ca.example.test "no reply"; do
        [[ "${all,,}" != *"${secret}"* ]]
    done
}
