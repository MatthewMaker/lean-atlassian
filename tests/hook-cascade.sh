#!/usr/bin/env bash
#
# Tests the SessionStart hook's settings-file cascade.
#
# The hook is the plugin's only executable code, and its failure mode is quiet:
# when it finds nothing it prints `{}` and the session simply goes without the
# injected cloud_id. A malformed emission is worse — it lands in every session
# of every install. So the invariants worth pinning are (a) the precedence
# order, (b) that the legacy filename still resolves, and (c) that whatever is
# emitted is always parseable JSON.
#
# Run from anywhere: tests/hook-cascade.sh

set -uo pipefail

HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/plugins/lean-atlassian/hooks/load-atlassian-config.sh"
[[ -x "$HOOK" ]] || { echo "FAIL: hook not executable at $HOOK"; exit 1; }

SB="$(mktemp -d)"
trap 'rm -rf "$SB"' EXIT
mkdir -p "$SB/proj/.claude" "$SB/cfg"

failures=0

# Run the hook against the sandbox tiers and echo its raw stdout.
run_hook() {
    CLAUDE_PROJECT_DIR="$SB/proj" CLAUDE_CONFIG_DIR="$SB/cfg" "$HOOK"
}

# Write a settings file with a given cloud_id, plus any extra frontmatter lines.
write_settings() {
    local path="$1" id="$2"; shift 2
    { printf -- '---\ncloud_id: "%s"\nsite_url: "https://example.test"\n' "$id"
      for line in "$@"; do printf '%s\n' "$line"; done
      printf -- '---\n'
    } > "$path"
}

# Every emission must parse as JSON, no matter which branch produced it.
assert_json() {
    local label="$1" out="$2"
    if ! printf '%s' "$out" | jq -b -e . >/dev/null 2>&1; then
        echo "FAIL [$label]: emitted invalid JSON:"; printf '%s\n' "$out"
        failures=$((failures + 1)); return 1
    fi
}

# Assert the hook stayed silent — `{}` with no additionalContext.
assert_silent() {
    local label="$1" out; out="$(run_hook)"
    assert_json "$label" "$out" || return
    if [[ "$(printf '%s' "$out" | jq -b -c .)" != "{}" ]]; then
        echo "FAIL [$label]: expected {} but got:"; printf '%s\n' "$out"
        failures=$((failures + 1)); return
    fi
    echo "ok   [$label]"
}

# Assert which cloud_id won, and optionally which file it was read from.
assert_resolves() {
    local label="$1" want_id="$2" want_src="${3:-}" out ctx
    out="$(run_hook)"
    assert_json "$label" "$out" || return
    ctx="$(printf '%s' "$out" | jq -b -r '.hookSpecificOutput.additionalContext')"
    if ! grep -qF -- "- cloud_id: $want_id" <<<"$ctx"; then
        echo "FAIL [$label]: expected cloud_id $want_id in:"; printf '%s\n' "$ctx"
        failures=$((failures + 1)); return
    fi
    if [[ -n "$want_src" ]] && ! grep -qF -- "(loaded from $want_src)" <<<"$ctx"; then
        echo "FAIL [$label]: expected source '$want_src' in:"; printf '%s\n' "$ctx"
        failures=$((failures + 1)); return
    fi
    echo "ok   [$label]"
}

# 1. Nothing configured anywhere.
assert_silent "no config -> {}"

# 2. Legacy global name alone still resolves (back-compat after the rename).
write_settings "$SB/cfg/private-atlassian.local.md" GLOBAL-LEGACY
assert_resolves "legacy global resolves" GLOBAL-LEGACY "$SB/cfg/private-atlassian.local.md"

# 3. Current name beats legacy within the same tier.
write_settings "$SB/cfg/lean-atlassian.local.md" GLOBAL-CURRENT
assert_resolves "current beats legacy (global)" GLOBAL-CURRENT

# 4. Project tier beats global even under the legacy name — the per-project
#    override must not be defeated by a newer filename one tier up.
write_settings "$SB/proj/.claude/private-atlassian.local.md" PROJ-LEGACY
assert_resolves "project legacy beats global current" PROJ-LEGACY \
    "project .claude/private-atlassian.local.md"

# 5. Full cascade populated: project + current name wins outright.
write_settings "$SB/proj/.claude/lean-atlassian.local.md" PROJ-CURRENT
assert_resolves "project current wins cascade" PROJ-CURRENT \
    "project .claude/lean-atlassian.local.md"

# 6. Optional scalars appear only when configured.
rm -f "$SB/proj/.claude"/*.md "$SB/cfg"/*.md
write_settings "$SB/cfg/lean-atlassian.local.md" WITH-OPTIONALS \
    'account_id: "712020:abc"' 'project_key: "MYPROJ"'
assert_resolves "optional scalars present" WITH-OPTIONALS
out="$(run_hook)"; ctx="$(printf '%s' "$out" | jq -b -r '.hookSpecificOutput.additionalContext')"
for want in 'account_id: 712020:abc' 'project_key: MYPROJ'; do
    grep -qF -- "- $want" <<<"$ctx" || { echo "FAIL: missing $want"; failures=$((failures + 1)); }
done
write_settings "$SB/cfg/lean-atlassian.local.md" NO-OPTIONALS
ctx="$(run_hook | jq -b -r '.hookSpecificOutput.additionalContext')"
for absent in account_id project_key; do
    grep -qF -- "- $absent:" <<<"$ctx" && { echo "FAIL: $absent leaked when unset"; failures=$((failures + 1)); }
done
echo "ok   [optional scalars gated on presence]"

# 7. The unedited example placeholder counts as unconfigured, not as a cloud_id.
printf -- '---\ncloud_id: "your-cloud-id-here"\n---\n' > "$SB/cfg/lean-atlassian.local.md"
assert_silent "placeholder -> {}"

# 8. Values containing JSON metacharacters must not break the emission.
write_settings "$SB/cfg/lean-atlassian.local.md" 'weird"id\with'
assert_resolves 'quotes and backslashes stay valid JSON' 'weird"id\with'

# 9. A configured session names the skill and carries the fallback rules.
ctx="$(run_hook | jq -b -r '.hookSpecificOutput.additionalContext')"
if grep -qF 'load the lean-atlassian:atlassian-mediation skill' <<<"$ctx" \
    && grep -qF 'content_format: markdown' <<<"$ctx"; then
    echo "ok   [skill pointer and fallback rules injected]"
else
    echo "FAIL [skill pointer]: missing from:"; printf '%s\n' "$ctx"; failures=$((failures + 1))
fi

# 10. Trailing YAML comments are not part of the value. An empty quoted value
#    with a comment (the shape SKILL.md's template writes) stays unset.
write_settings "$SB/cfg/lean-atlassian.local.md" COMMENTED \
    'account_id: ""            # optional — your Jira accountId' \
    'project_key: MYPROJ   # optional — default project key'
ctx="$(run_hook | jq -b -r '.hookSpecificOutput.additionalContext')"
if grep -qF -- '- account_id:' <<<"$ctx"; then
    echo "FAIL [commented empty value]: account_id injected:"; grep -F -- '- account_id:' <<<"$ctx"
    failures=$((failures + 1))
elif ! grep -qF -- '- project_key: MYPROJ (' <<<"$ctx"; then
    echo "FAIL [commented unquoted value]: expected project_key MYPROJ in:"; printf '%s\n' "$ctx"
    failures=$((failures + 1))
else
    echo "ok   [trailing comments stripped]"
fi

# 11. Only the frontmatter is read. Field-like lines in the body (the example
#     file's sample block) must not stand in for missing frontmatter fields.
# shellcheck disable=SC2016  # literal Markdown fences
{ printf -- '---\ncloud_id: "FRONT"\nsite_url: "https://example.test"\n---\n\n'
  printf -- '```yaml\n---\ncloud_id: "BODY"\naccount_id: "712020:body"\nproject_key: "BODY"\n---\n```\n'
} > "$SB/cfg/lean-atlassian.local.md"
assert_resolves "frontmatter wins over body sample" FRONT
ctx="$(run_hook | jq -b -r '.hookSpecificOutput.additionalContext')"
if grep -qE -- '- (account_id|project_key):' <<<"$ctx"; then
    echo "FAIL [body fields ignored]: leaked from the body:"; grep -E -- '- (account_id|project_key):' <<<"$ctx"
    failures=$((failures + 1))
else
    echo "ok   [body fields ignored]"
fi
printf -- 'cloud_id: "NO-FRONTMATTER"\n' > "$SB/cfg/lean-atlassian.local.md"
assert_silent "no frontmatter -> {}"

# 12. A project dir whose .claude IS the config dir (a session in $HOME) reads
#     the file as global, not as a project file.
#     Checked by the same path, and through a symlink where `ln -s` makes one:
#     Git Bash copies the directory instead unless native symlinks are on, and
#     a copy is rightly a project file.
mkdir -p "$SB/home/.claude"
write_settings "$SB/home/.claude/lean-atlassian.local.md" HOME-SESSION
ctx="$(CLAUDE_PROJECT_DIR="$SB/home" CLAUDE_CONFIG_DIR="$SB/home/.claude" "$HOOK" | jq -b -r '.hookSpecificOutput.additionalContext')"
if grep -qF -- "(loaded from $SB/home/.claude/lean-atlassian.local.md)" <<<"$ctx"; then
    echo "ok   [project .claude == config dir -> global]"
else
    echo "FAIL [project .claude == config dir]: got:"; printf '%s\n' "$ctx"; failures=$((failures + 1))
fi
write_settings "$SB/cfg/lean-atlassian.local.md" HOME-SESSION
mkdir -p "$SB/linked"; ln -s "$SB/cfg" "$SB/linked/.claude"
if [[ -L "$SB/linked/.claude" ]]; then
    ctx="$(CLAUDE_PROJECT_DIR="$SB/linked" CLAUDE_CONFIG_DIR="$SB/cfg" "$HOOK" | jq -b -r '.hookSpecificOutput.additionalContext')"
    if grep -qF -- "(loaded from $SB/cfg/lean-atlassian.local.md)" <<<"$ctx"; then
        echo "ok   [project .claude symlinked to config dir -> global]"
    else
        echo "FAIL [project .claude symlinked to config dir]: got:"; printf '%s\n' "$ctx"; failures=$((failures + 1))
    fi
else
    echo "skip [project .claude symlinked to config dir]: ln -s made no symlink here"
fi

# 13. As the SubagentStart hook it emits that event, carries the settings, and
#     leaves out the skill pointer: the researcher agent has no Skill tool.
write_settings "$SB/cfg/lean-atlassian.local.md" SUBAGENT
out="$(CLAUDE_PROJECT_DIR="$SB/proj" CLAUDE_CONFIG_DIR="$SB/cfg" "$HOOK" SubagentStart)"
assert_json "subagent emission" "$out" && {
    ctx="$(jq -b -r '.hookSpecificOutput.additionalContext' <<<"$out")"
    if [[ "$(jq -b -r '.hookSpecificOutput.hookEventName' <<<"$out")" != SubagentStart ]]; then
        echo "FAIL [subagent event name]: got $out"; failures=$((failures + 1))
    elif ! grep -qF -- '- cloud_id: SUBAGENT' <<<"$ctx"; then
        echo "FAIL [subagent settings]: missing cloud_id in:"; printf '%s\n' "$ctx"; failures=$((failures + 1))
    elif grep -qF 'atlassian-mediation skill' <<<"$ctx"; then
        echo "FAIL [subagent skill pointer]: should be absent:"; printf '%s\n' "$ctx"; failures=$((failures + 1))
    else
        echo "ok   [SubagentStart: settings, no skill pointer]"
    fi
}

# 14. Settings files saved by Windows tools read the same: CRLF line endings, a
#     UTF-8 byte-order mark, or UTF-16 with a BOM (Windows PowerShell 5.1's `>`).
#     The cloud_id line must match whole, so a stray \r fails it.
# Re-encode stdin (LF, UTF-8) as the named variant.
encode() {
    case "$1" in
        crlf)     awk '{ printf "%s\r\n", $0 }' ;;
        bom)      printf '\xef\xbb\xbf'; cat ;;
        bom-crlf) printf '\xef\xbb\xbf'; awk '{ printf "%s\r\n", $0 }' ;;
        utf16le)  printf '\xff\xfe'; awk '{ printf "%s\r\n", $0 }' | iconv -f UTF-8 -t UTF-16LE ;;
        utf16be)  printf '\xfe\xff'; awk '{ printf "%s\r\n", $0 }' | iconv -f UTF-8 -t UTF-16BE ;;
    esac
}
rm -f "$SB/proj/.claude"/*.md "$SB/cfg"/*.md
for enc in crlf bom bom-crlf utf16le utf16be; do
    write_settings "$SB/plain.md" "ENC-$enc"
    encode "$enc" < "$SB/plain.md" > "$SB/cfg/lean-atlassian.local.md"
    out="$(run_hook)"
    assert_json "$enc settings file" "$out" || continue
    if grep -qxF -- "- cloud_id: ENC-$enc" <<<"$(jq -b -r '.hookSpecificOutput.additionalContext // ""' <<<"$out")"; then
        echo "ok   [$enc settings file]"
    else
        echo "FAIL [$enc settings file]: got $out"; failures=$((failures + 1))
    fi
done

# 15. The Current sprint body section: the id while current, a refresh
#     instruction once ended or unusable, nothing without the section. Fenced
#     samples never count, and a name with quotes still yields valid JSON.
rm -f "$SB/proj/.claude"/*.md "$SB/cfg"/*.md
# Write a global settings file whose body holds the given lines.
write_body() {
    { printf -- '---\ncloud_id: "SPRINT"\nsite_url: "https://example.test/"\n'
      [[ -n "${LINK:-}" ]] && printf 'link_issue_keys: %s\n' "$LINK"
      printf -- '---\n\n'
      for line in "$@"; do printf '%s\n' "$line"; done
      printf '\n## People cache (auto-maintained)\n\n- id: 999\n'
    } > "$SB/cfg/lean-atlassian.local.md"
}
# Expect the injected context to contain (want=has) or lack (want=lacks) TEXT.
expect_ctx() {
    local label="$1" want="$2" text="$3" out ctx
    out="$(run_hook)"
    assert_json "$label" "$out" || return
    ctx="$(jq -b -r '.hookSpecificOutput.additionalContext // ""' <<<"$out")"
    if { [[ "$want" == has ]] && ! grep -qF -- "$text" <<<"$ctx"; } \
        || { [[ "$want" == lacks ]] && grep -qF -- "$text" <<<"$ctx"; }; then
        echo "FAIL [$label]: expected context to $want '$text':"; printf '%s\n' "$ctx"
        failures=$((failures + 1)); return
    fi
    echo "ok   [$label]"
}
SECTION='## Current sprint (auto-maintained)'

write_body "$SECTION" "" "- board: 7" "- sprint: Sprint 9" "- id: 123" "- ends: 2999-01-01T06:00:00.000Z"
expect_ctx "sprint current (timestamp)" has "- current sprint: Sprint 9, id 123 (board 7, ends 2999-01-01T06:00:00)."
expect_ctx "sprint line: transition takes the id" has 'For transitionJiraIssue pass sprint: {"id": "123"}'
expect_ctx "sprint line: create takes the same object" has 'createJiraIssue takes the same sprint object, or {"state": "active"}'
expect_ctx "sprint line: no assignToSprint" lacks 'assignToSprint'
expect_ctx "sprint line: sub-tasks skip the sprint" has "A sub-task takes its parent's sprint"
write_body "$SECTION" "" "- board: 7" "- sprint: Sprint 8" "- id: 122" "- ends: 2000-01-01T06:00:00.000Z"
expect_ctx "sprint expired (timestamp)" has "- current sprint: expired (Sprint 8 ended 2000-01-01T06:00:00)"
expect_ctx "expired names the board" has 'inputs {boardId: "7", includeIssues: false}'
expect_ctx "expired names the file" has "rewrite the Current sprint section of $SB/cfg/lean-atlassian.local.md"
expect_ctx "expired gives no id" lacks "id 122"
write_body "$SECTION" "- board: 7" "- sprint: Sprint 9" "- id: 123" "- ends: 2999-12-31"
expect_ctx "sprint current (bare date)" has "- current sprint: Sprint 9, id 123"
write_body "$SECTION" "- board: 7" "- sprint: Sprint 8" "- id: 122" "- ends: 2000-12-31"
expect_ctx "sprint expired (bare date)" has "expired (Sprint 8 ended 2000-12-31)"
write_body "$SECTION" "- board: 7" "- sprint: Sprint 9" "- id: soon" "- ends: 2999-12-31"
expect_ctx "sprint id not numeric" has "the cached sprint has no numeric id"
write_body "$SECTION" "- board: 7" "- id: 123" "- ends: next week"
expect_ctx "sprint end unreadable" has "the cached sprint is unreadable"
write_body "$SECTION" '- sprint: The "big" one \ v2' "- id: 5" "- ends: 2999-12-31"
expect_ctx "sprint name with quotes" has 'The "big" one \ v2, id 5'
write_body '```markdown' "$SECTION" "- board: 7" "- id: 123" "- ends: 2999-12-31" '```'
expect_ctx "fenced sprint section ignored" lacks "current sprint"
write_body
expect_ctx "no sprint section" lacks "current sprint"
write_body "$SECTION" "- board: 7" "- sprint: Sprint 9" "- id: 123" "- ends: 2999-12-31"
out="$(CLAUDE_PROJECT_DIR="$SB/proj" CLAUDE_CONFIG_DIR="$SB/cfg" "$HOOK" SubagentStart)"
if assert_json "subagent sprint" "$out" && grep -qF -- "- current sprint: Sprint 9, id 123" <<<"$(jq -b -r '.hookSpecificOutput.additionalContext' <<<"$out")"; then
    echo "ok   [SubagentStart carries the sprint]"
else
    echo "FAIL [SubagentStart carries the sprint]: got $out"; failures=$((failures + 1))
fi

# 16. link_issue_keys: a truthy value adds the link rule built from site_url
#     (trailing slash dropped); absent or false adds nothing.
for v in true TRUE yes 1; do
    LINK="$v" write_body
    expect_ctx "link_issue_keys: $v" has "[PROJ-123](https://example.test/browse/PROJ-123)"
done
for v in false no ""; do
    LINK="$v" write_body
    expect_ctx "link_issue_keys: '$v'" lacks "/browse/"
done

if (( failures )); then echo; echo "$failures check(s) failed"; exit 1; fi
echo; echo "all hook cascade checks passed"
