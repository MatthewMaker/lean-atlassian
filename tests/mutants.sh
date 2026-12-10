#!/usr/bin/env bash
#
# Tests the tests: replaces each hook with a broken stand-in and checks that
# every test script covering that hook fails. A suite that passes against a
# hook that prints garbage, does nothing, or crashes isn't testing it.
#
# Each run works on a copy of plugins/ and tests/ in a temp directory, so the
# real hooks are never touched.
#
# Run from anywhere: tests/mutants.sh

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
failures=0

# Each hook, and the test scripts that must catch it breaking.
COVERAGE=(
    "load-atlassian-config.sh:hook-cascade.sh offers.sh"
    "approve-listed-operations.sh:approve-operations.sh"
    "check-write-echo.sh:check-write-echo.sh"
)

# Broken stand-ins: name, then the script body.
MUTANTS=(
    "garbage:echo 'not json'"
    "no-op:echo '{}'"
    "crash:exit 1"
)

# Copy the repo's plugins/ and tests/ into a fresh temp directory, replace
# HOOK there with the mutant BODY, and run TEST against the copy. Returns the
# test's exit status.
run_against_mutant() {
    local hook="$1" body="$2" test="$3" sandbox status
    sandbox="$(mktemp -d)"
    cp -R "$ROOT/plugins" "$ROOT/tests" "$sandbox/"
    # Overwriting in place keeps the file's executable bit.
    printf '#!/usr/bin/env bash\n%s\n' "$body" >"$sandbox/plugins/lean-atlassian/hooks/$hook"
    "$sandbox/tests/$test" >/dev/null 2>&1
    status=$?
    rm -rf "$sandbox"
    return "$status"
}

for entry in "${COVERAGE[@]}"; do
    hook="${entry%%:*}"
    for test in ${entry#*:}; do
        for mutant in "${MUTANTS[@]}"; do
            name="${mutant%%:*}"
            if run_against_mutant "$hook" "${mutant#*:}" "$test"; then
                echo "FAIL [$hook as $name]: $test still passed"
                failures=$((failures + 1))
            else
                echo "ok   [$hook as $name]: $test failed"
            fi
        done
    done
done

if (( failures )); then
    echo "$failures mutant(s) survived"
    exit 1
fi
echo "mutants: every broken hook was caught"
