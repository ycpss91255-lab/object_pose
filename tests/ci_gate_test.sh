#!/bin/sh
# Checks that the CI workflow defines the required `gate` job:
#   - triggers on pull_request, merge_group, and push to main
#   - has a job with id `gate` and `name: gate`
#   - that job runs `just test`
# Usage: sh tests/ci_gate_test.sh [workflow-file]
# POSIX sh + awk/grep only. Supports block-style YAML mappings (the form the
# workflow is written in); flow-style mappings like `push: {branches: [main]}`
# are not parsed.
set -u

WF=${1:-.github/workflows/ci.yaml}
fails=0

fail() {
    echo "FAIL: $*"
    fails=$((fails + 1))
}

# yaml MODE KEY < text
# Looks at the direct children (shallowest indentation) of the YAML text on
# stdin and, for the first one named KEY (optionally quoted):
#   MODE=has   -> exit 0 if found, 1 otherwise
#   MODE=value -> print the inline value after `KEY:` (comment/quotes stripped)
#   MODE=block -> print the indented lines nested under KEY
# Blank lines and full-line comments are ignored.
yaml() {
    awk -v mode="$1" -v key="$2" -v q="'" '
        function indent(s) { match(s, /^ */); return RLENGTH }
        /^[[:space:]]*(#|$)/ { next }
        { n++; line[n] = $0; ind[n] = indent($0) }
        END {
            if (n == 0) exit 1
            min = ind[1]
            for (i = 2; i <= n; i++) if (ind[i] < min) min = ind[i]
            re = "^[\"" q "]?" key "[\"" q "]?:([[:space:]]|$)"
            for (i = 1; i <= n; i++) {
                if (ind[i] != min) continue
                s = substr(line[i], min + 1)
                if (s !~ re) continue
                if (mode == "value") {
                    sub(/^[^:]*:/, "", s)
                    sub(/[[:space:]]+#.*$/, "", s)
                    gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
                    gsub("[\"" q "]", "", s)
                    print s
                } else if (mode == "block") {
                    for (j = i + 1; j <= n && ind[j] > min; j++) print line[j]
                }
                exit 0
            }
            exit 1
        }'
}

# list_has ITEM: stdin is either an inline list value `[a, b]` / scalar, or
# block-list lines `- a`; exit 0 if ITEM is one of the entries.
list_has() {
    tr ',[]' '\n\n\n' |
        sed -e 's/^[[:space:]]*-[[:space:]]*//' -e 's/[[:space:]]#.*$//' \
            -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e "s/[\"']//g" |
        grep -qx "$1"
}

if [ ! -f "$WF" ]; then
    echo "FAIL: workflow file $WF does not exist"
    exit 1
fi

# ---- triggers
if ! yaml has on <"$WF"; then
    fail "no top-level 'on:' in $WF"
else
    on_block=$(yaml block on <"$WF")
    for ev in pull_request merge_group push; do
        printf '%s\n' "$on_block" | yaml has "$ev" ||
            fail "'on:' has no '$ev' trigger"
    done
    push_block=$(printf '%s\n' "$on_block" | yaml block push)
    branches=$(
        printf '%s\n' "$push_block" | yaml value branches
        printf '%s\n' "$push_block" | yaml block branches
    )
    printf '%s\n' "$branches" | list_has main ||
        fail "'on.push.branches' does not include 'main'"
fi

# ---- gate job
if ! yaml has jobs <"$WF"; then
    fail "no top-level 'jobs:' in $WF"
else
    jobs_block=$(yaml block jobs <"$WF")
    if ! printf '%s\n' "$jobs_block" | yaml has gate; then
        fail "'jobs:' has no job with id 'gate'"
    else
        gate_block=$(printf '%s\n' "$jobs_block" | yaml block gate)
        name=$(printf '%s\n' "$gate_block" | yaml value name)
        [ "$name" = "gate" ] ||
            fail "job 'gate' must have 'name: gate' (got '${name}')"
        steps=$(printf '%s\n' "$gate_block" | yaml block steps)
        printf '%s\n' "$steps" |
            sed -e '/^[[:space:]]*#/d' -e 's/[[:space:]]#.*$//' |
            grep -Eq '(^|[^[:alnum:]_-])just[[:space:]]+test([[:space:]]|$)' ||
            fail "job 'gate' has no step that runs 'just test'"
    fi
fi

if [ "$fails" -ne 0 ]; then
    echo "ci_gate_test: $fails check(s) failed"
    exit 1
fi
echo "PASS: ci_gate_test"
