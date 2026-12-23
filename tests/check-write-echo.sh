#!/usr/bin/env bash
#
# Tests the PostToolUse hook that compares a Jira write's request with the
# issue it returns.
#
# Every write case below was reproduced against the live v2 server on
# 2026-11-19 on throwaway issues: each call reported success and
# left the field unset. The fixtures are trimmed copies of those responses
# with placeholder ids. The silent cases pin the other direction: a write that
# did apply must not get a note, and anything unparseable emits `{}`.
#
# Run from anywhere: tests/check-write-echo.sh

set -uo pipefail

HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/plugins/lean-atlassian/hooks/check-write-echo.sh"
[[ -x "$HOOK" ]] || { echo "FAIL: hook not executable at $HOOK"; exit 1; }

failures=0
ME="712020:aaaaaaaa-1111-2222-3333-444444444444"
ME_OBJ='{"accountId": "'"$ME"'", "displayName": "Alice Smith", "emailAddress": "alice@example.com"}'

# Build a PostToolUse payload: TOOL, its INPUT, and the returned issue's
# FIELDS (merged over empty defaults). AGE is how many seconds ago the issue
# was last updated; ZONE "cst" writes that time with a -0600 offset, as Jira
# does for a US Central site.
payload() {
    local tool="$1" input="$2" fields="${3:-"{}"}" age="${4:-5}" zone="${5:-utc}"
    jq -b -nc --arg t "mcp__claude_ai_Atlassian_MCP__$tool" --argjson in "$input" \
        --argjson f "$fields" --argjson age "$age" --arg zone "$zone" '
        ((now - $age) | floor) as $u
        | (if $zone == "cst" then ($u - 21600 | strftime("%Y-%m-%dT%H:%M:%S.123-0600"))
           else ($u | strftime("%Y-%m-%dT%H:%M:%S.123+0000")) end) as $updated
        | {hook_event_name: "PostToolUse", tool_name: $t, tool_input: $in,
           tool_response: ({issues: {nodes: [{key: "PROJ-1", fields: (
               {summary: "s", components: [], labels: [], assignee: null,
                priority: {name: "Medium"}, updated: $updated} + $f)}]}} | tojson)}'
}

# Run the hook on stdin; fail on anything that isn't valid JSON or that
# writes to stderr. Called in a subshell, so the caller counts the failure.
run() {
    local label="$1" out err
    err="$(mktemp)"
    out="$("$HOOK" 2>"$err")"
    if [[ -s "$err" ]] || ! printf '%s' "$out" | jq -b -e . >/dev/null 2>&1; then
        echo "FAIL [$label]: emitted invalid JSON or stderr:" >&2
        printf '%s\n' "$out" >&2; cat "$err" >&2; rm -f "$err"
        return 1
    fi
    rm -f "$err"
    printf '%s' "$out"
}

# Expect a note whose text contains every PATTERN (fixed strings).
expect_note() {
    local label="$1" input="$2"; shift 2
    local out ctx p
    out="$(printf '%s' "$input" | run "$label")" || { failures=$((failures + 1)); return; }
    ctx="$(printf '%s' "$out" | jq -b -r '.hookSpecificOutput.additionalContext // empty')"
    if [[ -z "$ctx" || "$(printf '%s' "$out" | jq -b -r '.hookSpecificOutput.hookEventName')" != PostToolUse ]]; then
        echo "FAIL [$label]: expected a PostToolUse note, got: $out"
        failures=$((failures + 1)); return
    fi
    for p in "$@"; do
        if [[ "$ctx" != *"$p"* ]]; then
            echo "FAIL [$label]: note lacks '$p':"; printf '%s\n' "$ctx"
            failures=$((failures + 1)); return
        fi
    done
}

# Expect exactly `{}`.
expect_silent() {
    local label="$1" input="$2" out
    out="$(printf '%s' "$input" | run "$label")" || { failures=$((failures + 1)); return; }
    if [[ "$(printf '%s' "$out" | jq -b -c .)" != "{}" ]]; then
        echo "FAIL [$label]: expected {}, got: $out"
        failures=$((failures + 1))
    fi
}

# --- Silent failures seen live ------------------------------------------------

# The bare string under an object `fields` left the assignee null, and
# `updated` didn't move. Seen before editJiraIssue's `fields` became a list.
expect_note "edit: bare-string assignee in fields" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "fields": {"assignee": "'"$ME"'"}}' '{}' 600 cst)" \
    "assignee: asked for $ME, but it is unset" "\`assignee\` is a top-level parameter"

# The same with a valid field alongside: labels saved and `updated` moved, so
# only the echo comparison catches the assignee.
expect_note "edit: bare-string assignee next to a field that saved" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "fields": {"assignee": "'"$ME"'", "labels": ["x"]}}' '{"labels": ["x"]}' 2)" \
    "assignee: asked for $ME"

# camelCase `additionalFields` dropped whole.
expect_note "create: camelCase additionalFields" \
    "$(payload createJiraIssue '{"projectKey": "PROJ", "summary": "s", "issueType": "Task", "additionalFields": {"components": [{"name": "Server"}]}}')" \
    "components: server missing" "no parameter \`additionalFields\`" "do not create it again"

# components and the sprint field as top-level parameters.
expect_note "create: top-level components and customfield" \
    "$(payload createJiraIssue '{"projectKey": "PROJ", "summary": "s", "issueType": "Task", "components": [{"name": "Server"}], "customfield_10020": 875}')" \
    "components: server missing" "\`components\`, \`customfield_10020\`"

# createJiraIssue lost `additional_fields` in a server update (issue 28);
# fields with no top-level parameter now go in a `fields` list.
expect_note "create: additional_fields no longer exists" \
    "$(payload createJiraIssue '{"projectKey": "PROJ", "summary": "s", "issueType": "Task", "additional_fields": {"components": [{"name": "Server"}]}}')" \
    "components: server missing" "no parameter \`additional_fields\`" "go in the \`fields\` list"

# createJiraIssue's `assignToSprint` became a `sprint` object (2026-12-23).
expect_note "create: assignToSprint no longer exists" \
    "$(payload createJiraIssue '{"projectKey": "PROJ", "summary": "s", "issueType": "Task", "assignToSprint": "active"}')" \
    "no parameter \`assignToSprint\`"

# editJiraIssue lost `additional_fields` in a later server update.
expect_note "edit: additional_fields no longer exists" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "additional_fields": {"components": [{"name": "Server"}]}}')" \
    "components: server missing" "no parameter \`additional_fields\`" "go in the \`fields\` list"

# --- Drops inside create's `fields` list ----------------------------------------
# Not live repros: no drop through the list has been seen yet. These pin that
# the list's entries are compared at all, whichever selector they use.

expect_note "create: priority by name in fields list not applied" \
    "$(payload createJiraIssue '{"projectKey": "PROJ", "summary": "s", "issueType": "Task", "fields": [{"name": "Priority", "value": {"name": "High"}}]}')" \
    "priority: asked for high, but it is Medium"
expect_note "create: components by id in fields list not applied" \
    "$(payload createJiraIssue '{"projectKey": "PROJ", "summary": "s", "issueType": "Task", "fields": [{"id": "components", "value": ["Server"]}]}')" \
    "components: server missing"
expect_note "create: labels by key in fields list not applied" \
    "$(payload createJiraIssue '{"projectKey": "PROJ", "summary": "s", "issueType": "Task", "fields": [{"key": "labels", "value": ["x"]}]}')" \
    "labels: x missing"
expect_note "create: {id} assignee not applied" \
    "$(payload createJiraIssue '{"projectKey": "PROJ", "summary": "s", "issueType": "Task", "assignee": {"id": "'"$ME"'"}}')" \
    "assignee: asked for $ME, but it is unset" "fix it with editJiraIssue" "\`assignee\` is a top-level parameter"

# A field the response doesn't echo, on an edit that changed nothing.
expect_note "edit: non-echoed field, updated left behind" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "fields": {"customfield_10010": 3}}' '{}' 600)" \
    "no change recorded" "customfield_10010"
expect_note "edit: -0600 offset parsed" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "fields": [{"name": "Story Points", "value": 3}]}' '{}' 600 cst)" \
    "no change recorded" "Story Points"

expect_note "edit: clearing the assignee didn't" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "fields": {"assignee": null}}' '{"assignee": '"$ME_OBJ"'}')" \
    "asked to clear it, but it is Alice Smith"

# --- Writes that applied ---------------------------------------------------------

expect_silent "edit: object-form assignee" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "fields": {"assignee": {"accountId": "'"$ME"'"}}}' '{"assignee": '"$ME_OBJ"'}')"
expect_silent "edit: top-level assignee by id" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "assignee": {"id": "'"$ME"'"}}' '{"assignee": '"$ME_OBJ"'}')"
expect_silent "edit: assignee by email" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "assignee": {"name": "ALICE@example.com"}}' '{"assignee": '"$ME_OBJ"'}')"
expect_silent "create: everything in its place" \
    "$(payload createJiraIssue '{"projectKey": "PROJ", "summary": "s", "issueType": "Task", "assignee": {"id": "'"$ME"'"}, "labels": ["a"], "priority": "High", "sprint": {"state": "active"}, "fields": [{"name": "Components", "value": [{"name": "server"}]}, {"id": "customfield_10010", "value": 3}]}' \
        '{"assignee": '"$ME_OBJ"', "labels": ["a"], "priority": {"name": "High"}, "components": [{"name": "Server"}]}')"
# Live, 2026-12-23: a sub-task created with a sprint by id. While the snapshot
# still listed `assignToSprint`, the hook called `sprint` an unknown parameter.
expect_silent "create: sub-task with sprint by id" \
    "$(payload createJiraIssue '{"projectKey": "PROJ", "summary": "s", "issueType": "Sub-task", "parent": "PROJ-2", "assignee": {"id": "'"$ME"'"}, "sprint": {"id": "123"}, "description": "d"}' '{"assignee": '"$ME_OBJ"'}')"
for form in '{"name": "Sprint 9"}' '{"state": "active"}'; do
    expect_silent "create: sprint as $form" \
        "$(payload createJiraIssue '{"projectKey": "PROJ", "summary": "s", "issueType": "Task", "sprint": '"$form"'}')"
done
expect_silent "create: assignee by name" \
    "$(payload createJiraIssue '{"projectKey": "PROJ", "summary": "s", "issueType": "Task", "assignee": {"name": "alice@example.com"}}' '{"assignee": '"$ME_OBJ"'}')"
expect_silent "edit: non-echoed field, updated just now" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "fields": {"customfield_10010": 3}}' '{}' 3)"
expect_silent "edit: echoed field already held the value" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "fields": {"labels": ["x"]}}' '{"labels": ["x"]}' 600)"
expect_silent "edit: echoed field in the list already held the value" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "fields": [{"name": "Labels", "value": ["x"]}]}' '{"labels": ["x"]}' 600)"
expect_silent "edit: rank only" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "rankBeforeIssue": "PROJ-2"}' '{}' 600)"

# --- Payloads the hook must leave alone -----------------------------------------

expect_silent "response as MCP content blocks" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "fields": {"assignee": {"accountId": "'"$ME"'"}}}' '{"assignee": '"$ME_OBJ"'}' \
        | jq -b -c '.tool_response = [{type: "text", text: .tool_response}]')"
expect_note "content blocks still compared" \
    "$(payload editJiraIssue '{"issueIdOrKey": "PROJ-1", "fields": {"assignee": "'"$ME"'"}}' \
        | jq -b -c '.tool_response = [{type: "text", text: .tool_response}]')" \
    "assignee: asked for"
expect_silent "error response" \
    "$(payload createJiraIssue '{"additionalFields": {}}' | jq -b -c '.tool_response = ({data: {error: "TRANSITION_FAILED"}} | tojson)')"
expect_silent "response not JSON" \
    "$(payload createJiraIssue '{"additionalFields": {}}' | jq -b -c '.tool_response = "Error: something broke"')"
expect_silent "other tool" \
    "$(payload transitionJiraIssue '{"fields": {"resolution": "x"}}')"
expect_silent "stdin not JSON" "not json at all"
expect_silent "empty stdin" ""

# --- Schema snapshot --------------------------------------------------------------
# mcp-parameters.json is the hook's only list of each tool's parameters.

SNAPSHOT="$(dirname "$HOOK")/mcp-parameters.json"
if ! jq -b -e '
    (.captured | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$"))
    and ([.tools.createJiraIssue, .tools.editJiraIssue]
         | all(type == "object" and has("cloudId")
               and all(.[]; IN("string", "object", "array", "integer", "number", "boolean"))))
    ' "$SNAPSHOT" >/dev/null 2>&1; then
    echo "FAIL [snapshot]: $SNAPSHOT lacks a captured date or a tool, or has a non-type value"
    failures=$((failures + 1))
fi

# Every parameter in the snapshot is accepted. Null values keep the echo
# checks quiet, so only an unknown-parameter note could break the silence.
for op in createJiraIssue editJiraIssue; do
    expect_silent "$op: every snapshot parameter accepted" \
        "$(payload "$op" "$(jq -b -c --arg op "$op" '.tools[$op] | map_values(null)' "$SNAPSHOT")")"
done

# The docs name only parameters the snapshot has. A parameter Atlassian
# renames stays in the docs otherwise, and Claude keeps sending it: the docs
# said `assignToSprint` after the server had changed it to `sprint`. Checked:
# every plain `identifier` in mcp-tools-reference.md's createJiraIssue and
# editJiraIssue rows, and in the rows of jira-writes.md's field-placement
# table that don't send the field to the `fields` list.
REFS="$(dirname "$HOOK")/../skills/atlassian-mediation/references"
# shellcheck disable=SC2016  # the backticks are literal Markdown, not expansion
expect_doc_params() {
    local label="$1" op="$2" rows="$3" name missing=""
    if [[ -z "$rows" ]]; then
        echo "FAIL [$label]: found no rows to check"; failures=$((failures + 1)); return
    fi
    while IFS= read -r name; do
        jq -b -e --arg op "$op" --arg n "$name" '.tools[$op] | has($n)' "$SNAPSHOT" >/dev/null 2>&1 \
            || missing="$missing $name"
    done < <(printf '%s\n' "$rows" | grep -oE '`[A-Za-z_]+`' | tr -d '`' | sort -u)
    if [[ -n "$missing" ]]; then
        echo "FAIL [$label]: names parameters $op doesn't have:$missing"
        failures=$((failures + 1))
    fi
}
# The row for a tool, without its first cell (the tool's own name).
# shellcheck disable=SC2016  # the backticks are literal Markdown, not expansion
tool_row() {
    tr -d '\r' <"$REFS/mcp-tools-reference.md" | grep -E "^\| \`$1\` \|" | sed -E 's/^\| `[A-Za-z]+` \|//'
}
for op in createJiraIssue editJiraIssue; do
    expect_doc_params "tools reference: $op row" "$op" "$(tool_row "$op")"
done
# shellcheck disable=SC2016  # the backticks are literal Markdown, not expansion
expect_doc_params "jira-writes: field-placement table" createJiraIssue \
    "$(tr -d '\r' <"$REFS/jira-writes.md" \
        | awk '/^\| Field \| Where it goes \|/ {t = 1; next} t && !/^\|/ {exit} t' \
        | grep -vF 'the `fields` list' | grep -vE '^\|-')"

# Without a readable snapshot the unknown check is skipped; echo still runs.
nosnap="$(mktemp -d)"
cp "$HOOK" "$nosnap/"
for state in missing corrupt; do
    [[ "$state" == corrupt ]] && echo 'not json' >"$nosnap/mcp-parameters.json"
    out="$(payload createJiraIssue '{"projectKey": "PROJ", "summary": "s", "issueType": "Task", "additional_fields": {"components": [{"name": "Server"}]}}' \
        | HOOK="$nosnap/check-write-echo.sh" run "snapshot $state")" || { failures=$((failures + 1)); continue; }
    ctx="$(jq -b -r '.hookSpecificOutput.additionalContext // empty' <<<"$out")"
    if [[ "$ctx" != *"components: server missing"* || "$ctx" == *"no parameter"* ]]; then
        echo "FAIL [snapshot $state]: expected the echo note without an unknown-parameter line, got: $out"
        failures=$((failures + 1))
    fi
done
rm -rf "$nosnap"

if (( failures )); then
    echo "$failures check-write-echo test(s) failed"
    exit 1
fi
echo "check-write-echo: all tests passed"
