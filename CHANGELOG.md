# Changelog

Notable changes to the lean-atlassian plugin.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Versions below 0.7.0 were never tagged, so each heading links the commit that
carried the version bump in `plugin.json`.

## [Unreleased]

## [0.10.5] - 2026-12-23

### Fixed

- The Atlassian MCP server changed `createJiraIssue`: `assignToSprint` is now
  `sprint`, an object (`{"id": …}`, `{"name": …}` or `{"state": "active"}`),
  like `transitionJiraIssue`'s. The write-echo hook no longer flags a correct
  `sprint` as an unknown parameter, and flags `assignToSprint` instead. The
  session-start sprint line, `references/jira-writes.md`,
  `references/mcp-tools-reference.md` and the `.example` file use the new
  shape.
- `references/jira-writes.md` says a sub-task takes its parent's sprint, so a
  sprint passed for one changes nothing, and that a JQL search right after a
  create can miss the new issue.

### Development

- `tests/check-write-echo.sh` fails when `references/jira-writes.md`'s
  field-placement table or `references/mcp-tools-reference.md`'s create and
  edit rows name a parameter the schema snapshot lacks. It also replays the
  sub-task create the hook wrongly flagged, and accepts each form of `sprint`.
- `tests/hook-cascade.sh` checks what the session-start sprint line tells
  Claude about `createJiraIssue`.

## [0.10.4] - 2026-12-15

### Fixed

- The Atlassian MCP server changed `editJiraIssue`: `assignee` is now a
  top-level object, `fields` is a list of `{name|id|key, value}` entries, and
  `additional_fields` is gone. The write-echo hook no longer flags a correct
  top-level `assignee`, flags `additional_fields` instead, reads the `fields`
  list in its "no change recorded" check, and gives advice that matches.
- `transitionJiraIssue` now takes `sprint` (`{"id": …}`) and `targetStatus` or
  `transition` in place of `sprintId` and `transitionId`. The session-start
  line for the current sprint says so.
- `references/jira-writes.md` and `references/mcp-tools-reference.md` describe
  the new shapes.

### Changed

- The write-echo hook reads each tool's parameters from
  `hooks/mcp-parameters.json`, a dated snapshot of the live schemas, instead
  of lists inside the script. If the file can't be read, only the
  unknown-parameter check is skipped.
- `.gitattributes` keeps `.sh` and `.json` files LF-only in every checkout,
  Windows included.

### Development

- CI runs the hook tests on macOS (also under `/bin/bash` 3.2) and Windows
  Git Bash as well as Ubuntu. The tests now pass `-b` to `jq`, and the write
  echo tests no longer build JSON in a way bash 3.2 brace-expands.
- `tests/mutants.sh` swaps each hook for one that prints garbage, does
  nothing, or crashes, and fails unless every test script covering that hook
  fails.

## [0.10.3] - 2026-12-10

### Fixed

- The Atlassian MCP server removed `additional_fields` from
  `createJiraIssue`; fields with no top-level parameter now go in `fields`, a
  list of `{name|id|key, value}` entries, and `assignee` is an object
  (`{"id": …}` or `{"name": …}`). The write-echo hook no longer flags a
  correct create's `fields` as an unknown parameter, flags `additional_fields`
  on a create instead, compares values sent in the `fields` list, and reads
  `id` on an assignee. Its unknown-parameter advice names the right
  container for each tool.
  `references/jira-writes.md` and `references/mcp-tools-reference.md`
  describe the new create shape; `editJiraIssue` is unchanged.
- `tests/check-write-echo.sh` counted a hook that emitted invalid JSON as a
  pass: the failure was recorded inside a command substitution and lost. It
  now fails, and also fails on anything the hook writes to stderr.

## [0.10.2] - 2026-11-27

### Changed

- Creating an issue maps summary prefixes to Components and strips them even
  when the project's existing issues kept their prefixes. Only
  `component_prefix_strip: false` keeps a prefix, and only a Prefix exceptions
  entry stops a token from mapping.

## [0.10.1] - 2026-11-19

### Changed

- The one-time offer to copy the global settings into a repository is no
  longer made in a linked worktree (one made by `git worktree add`, which
  includes every worktree of a bare repository). The project settings file is
  read from the current checkout only, so a copy made there reached no other
  worktree and was deleted with it. The main checkout is still offered once.

## [0.10.0] - 2026-11-19

### Added

- `PostToolUse` hook `check-write-echo.sh` for `createJiraIssue` and
  `editJiraIssue`. The server drops a misplaced field without an error, so
  these calls can report success with a field unset. The hook compares the
  returned issue with the request and adds a note for Claude when the
  assignee, components, labels or priority didn't apply, when a top-level
  parameter isn't one the tool has, or when an edit of fields the response
  doesn't show left the issue's `updated` time unchanged. It never blocks.
  Each test case is a failure reproduced on the live server: a bare-string
  assignee under `editJiraIssue`'s `fields`, camelCase `additionalFields`, and
  top-level `components` or `customfield_*` on create.
- A `## Current sprint` section in the settings file body (board, sprint name,
  id, end date), which Claude writes and the `SessionStart` hook reads: it
  injects the sprint id until the end date passes, then tells Claude to look
  up the new sprint and rewrite the section.
- `link_issue_keys` setting: when `true`, Claude writes every Jira key in a
  reply as a `<site_url>/browse/<KEY>` link.
- `references/mcp-tools-reference.md` covers two causes of repeated
  `updateConfluenceContent` failures. Live docs reject every update with
  `snapshot_stale` until converted to a classic page
  (`convertConfluenceContentMode`, now listed). Classic pages with an old
  unpublished draft reject writes based on its `d1:` token, but accept a
  `v:` token from a read of the published version.

### Changed

- `references/jira-writes.md` covers resolutions (transition, then set a
  non-default resolution with `editJiraIssue`; don't follow the server's
  `resolution: null` repair hint), markdown checkboxes (stored as plain or
  struck-through bullets, indistinguishable on read), the bare-string assignee
  under `fields`, and says sprint moves need no read-back.

## [0.9.2] - 2026-11-04

### Fixed

- The `PreToolUse` auto-approve hook works with native Windows `jq.exe`. Its
  CRLF output left a trailing `\r` on the tool and operation names under Git
  Bash, so no listed operation ever matched and every call fell back to the
  normal prompt. The hook now calls `jq -b`.
- Settings files saved with a UTF-8 byte-order mark, or as UTF-16 with a
  byte-order mark (Windows PowerShell 5.1's `>`), now read the same as plain
  UTF-8. Before, either made the `SessionStart` hook treat the file as
  unconfigured, and UTF-16 also hid every listed operation from the
  auto-approve hook. Both hooks now read the file through one normalizing
  helper, `settings_text` in `lib.sh`, which also drops CR line endings so the
  parsers no longer rely on `[[:space:]]` matching `\r`.

## [0.9.1] - 2026-10-23

### Changed

- Jira searches default to 15 results in the skill as well as `/jira` (the
  skill said 10, 10–20, and passed `maxResults: 10`). Confluence stays at 10.
- The `atlassian-mediation` skill's description now also triggers on
  creating, editing, and transitioning Jira issues and on sprint moves, so the
  skill (and its pointer to `references/jira-writes.md`) loads for writes, not
  only reads.

### Fixed

- A repository whose copy offer was recorded before 0.9.0, under the old
  per-checkout marker, no longer gets the offer again in each of its other
  worktrees: the old marker is carried over to the repository the first time
  it's found.
- `references/jira-writes.md` no longer says `transitionJiraIssue` reports
  whether a sprint move happened; its response carries the workflow status,
  not the sprint. The paragraph is removed rather than reworded: the tool
  descriptions already cover read-back.
- CQL examples in `/confluence` and `references/cql-patterns.md` use
  `lastModified >= now("-7d")`; the bare `-7d` form fails to parse in CQL.
- Assigning an issue resolves the name with `listJiraIssueAssignableUsers`,
  which returns only people who can be assigned in the project, not
  `lookupJiraAccountId`, which still serves for filtering by a person.
- `editJiraIssue` is documented as taking `additional_fields` as well as
  `fields`, and `assignToSprint` as accepting a sprint name or `"active"` as
  well as an id.
- The single-issue fetch no longer claims the default view reports a comment
  count; only `view: "evidence"` does.
- Removed instructions that cost a call for no gain: the `Sprint:` slot in the
  `/jira` single-issue digest (Sprint isn't in the default view), the author
  in Confluence digests (results carry no name), the outline-then-full double
  fetch for a single Confluence page, the researcher's shape inspection before
  every `jq` extraction, and a Component re-fetch on every non-matching prefix
  (now at most once per project per session).
- A stale pointer in `references/jira-writes.md` to the removed read-back
  paragraph.

## [0.9.0] - 2026-10-21

Two changes can affect an existing install on upgrade. A project file's
`## Auto-approved operations` list is honoured without a confirmation step, so
a list that was waiting for one takes effect (see Removed). A settings file
with no `---` frontmatter block is treated as unconfigured (see Fixed).

### Added

- `SubagentStart` hook for the `atlassian-researcher` agent: the same
  `load-atlassian-config.sh`, run with `SubagentStart` as its argument, injects
  the settings into the agent's context. Before, the agent read only
  `.claude/lean-atlassian.local.md` and fell back to
  `getAccessibleAtlassianResources` with a global-only setup. A subagent gets
  no skill pointer and never makes or spends a one-time offer.
- CI `release` job: after checks pass on `main`, tags `v<version>` from
  `plugin.json` and publishes a GitHub Release with that version's CHANGELOG
  section, unless the tag already exists.

### Changed

- `tests/manifest-invariants.sh` now requires the newest released CHANGELOG
  heading to equal the `plugin.json` version, not just to appear somewhere.
- CI no longer cancels in-flight runs on `main`, only on pull requests.
- `SKILL.md` holds only what reads need (about 10 KB, from about 17 KB). Creating
  and editing issues, sprint moves, the settings file's caches and the
  `## Auto-approved operations` rules move to
  `skills/atlassian-mediation/references/jira-writes.md`, which `SKILL.md` and
  `/jira` point to before any write.
- The `SessionStart` context names the `atlassian-mediation` skill and repeats
  its three core read rules (digests, never raw JSON; `fields`/`maxResults` on
  JQL search; `content_format: markdown` on Confluence fetch), so they apply
  even when the skill's description is dropped from the skill listing.
- The skill's frontmatter `name` is kebab-case: `atlassian-mediation`.
- `/jira`'s create section no longer restates the skill's workflow, and sits
  after the numbered steps instead of splitting them.
- The skill's "save your settings" fallback checks the file is git-ignored
  before writing it, as the one-time copy offer already did.
- `atlassian-researcher` uses the `sonnet` model alias instead of the pinned
  `claude-sonnet-4-6`.
- The one-time offer to copy the global settings into a repository is made
  once per repository, not once per checkout path: worktrees of one
  repository share it, so a new worktree no longer asks again. A copy offer
  already made under the old per-path key still counts.

### Removed

- Confirmation of project approval lists: `trust-approval-list.sh`, the
  `${CLAUDE_PLUGIN_DATA}/trusted-lists` store, and the one-time "confirm"
  offer. A project file's `## Auto-approved operations` list is now honoured
  like a global one. **Behavior change:** a project list that was waiting for
  confirmation takes effect on upgrade, and so does any list a repository
  commits in `.claude/lean-atlassian.local.md`. An existing `trusted-lists`
  file is left in place and no longer read.

### Fixed

- Hook commands in `hooks.json` didn't quote the script path, so a plugin root
  containing a space (for example, under a `CLAUDE_CONFIG_DIR` with one) failed
  to run any hook. All three are quoted now, and `tests/manifest-invariants.sh`
  rejects an unquoted one and runs each command from a path with a space.
- A settings file copied from the `.example`, as the README's setup describes,
  auto-approved `addOrEditJiraIssueWorklog`, `createJiraIssueLink` and
  `createConfluenceComment`: the approval list was read from the example's
  fenced sample. Headings and bullets inside fenced code no longer count, and
  such a file now gets the one-time offer to add a real list.
- The `SessionStart` hook read frontmatter fields from anywhere in the file, so
  the example's sample `account_id`/`project_key` were injected when the
  frontmatter lacked them. It now reads only the frontmatter block; a file
  without one is treated as unconfigured.
- Trailing YAML comments were kept as part of a value, so the frontmatter
  template in SKILL.md (`account_id: ""   # optional …`) injected the comment
  as the accountId. Comments are now dropped.

## [0.8.0] - 2026-10-21

The plugin now targets the Atlassian MCP v2 server, which breaks installs still
on the v1 SSE connector: connect `https://mcp.atlassian.com/v2/mcp` in Claude
Code (the claude.ai "Atlassian MCP" connector). Settings files are unaffected.

### Added

- `.github/` issue forms, pull request template, and `CODEOWNERS`.
- `SECURITY.md`, describing what the settings file holds and how to report a
  finding.
- `PreToolUse` hook `approve-listed-operations.sh`: auto-approves Atlassian
  MCP v2 `executeRead`/`executeWrite` calls whose operation is listed under
  `## Auto-approved operations` in the resolved settings file. A project
  file's list counts only once the user has confirmed that exact set of
  operations; `executeDestructive` is never approved; anything unlisted falls
  through to the normal prompt. Requires `jq`.
- `trust-approval-list.sh`, which Claude runs after the user confirms a
  project list. Confirmations live in `${CLAUDE_PLUGIN_DATA}/trusted-lists`.
- One-time offers from the `SessionStart` hook, at most one per session and
  never repeated once made: copy a global-only setup into the current git
  repo's `.claude/`; add an `## Auto-approved operations` section where there
  is none; confirm an unconfirmed project list.
- `tests/approve-operations.sh` and `tests/offers.sh`, run in CI.

### Changed

- **Breaking:** the commands, agent, skill, and references now target the
  Atlassian MCP v2 server (`https://mcp.atlassian.com/v2/mcp`, tools
  `mcp__claude_ai_Atlassian_MCP__*`). The v1 SSE server, which Atlassian
  stopped supporting after 2026-06-30, is no longer supported. Renamed tools:
  `searchConfluenceUsingCql` → `searchConfluence`, `getConfluencePage` →
  `getConfluenceContent`, `addCommentToJiraIssue` →
  `addOrEditJiraIssueComment`. Project, Component, account, descendant, and
  remote-link lookups now go through `executeRead`.
- `createJiraIssue` field placement follows v2: `issueType`, `assignee`,
  `priority`, `labels`, and `assignToSprint` are top-level. Sprint moves on
  existing issues use `transitionJiraIssue`'s `sprintId` instead of writing
  `customfield_10020` with `editJiraIssue`.
- Confluence page reads ask for `content_format: "markdown"` and start from
  `detail: "outline"`, fetching the full body only when needed.
- The settings cascade moved into `hooks/lib.sh`, shared by both hooks. When
  the project's `.claude/` is the config directory itself (a session started
  in `$HOME`), the file is now treated as global rather than project-tier.
- `.shellcheckrc` lets shellcheck follow the sourced `lib.sh`.

## [0.7.0] - 2026-09-21

The plugin, marketplace, and settings file were renamed, which breaks existing
installs: remove and re-add the marketplace, then reinstall. Settings files are
unaffected.

### Changed

- **Renamed from `private-atlassian` to `lean-atlassian`** — the old name
  described the repository's former private visibility, not the plugin. The
  marketplace, plugin, plugin directory, and settings file all moved.
  Re-register with `/plugin marketplace add MatthewMaker/lean-atlassian` and
  `/plugin install lean-atlassian@lean-atlassian`.
- The `SessionStart` hook checks four candidate paths instead of two, accepting
  the legacy `private-atlassian.local.md` filename after the current name at
  both the project and global tier. Existing settings files need no migration.
  Project tier still beats global at either name.
- `plugin.json` is the sole declaration of the plugin version. It had been
  declared in three places and had already drifted — both manifests read 0.6.0
  while `SKILL.md` frontmatter still said 0.5.0.
- `$schema` in `marketplace.json` points at the URL the plugin-marketplace docs
  specify.

### Added

- `LICENSE` (MIT). The README declared the license but the file was absent.
- `repository` and `license` metadata on both manifests; `homepage` on
  `plugin.json`.
- Literal install commands in the README, which previously said only to install
  the plugin without saying how.
- `CLAUDE.md`, orienting future Claude Code sessions.
- `tests/hook-cascade.sh` — nine checks over the hook's settings-file
  precedence, optional-scalar gating, placeholder handling, and JSON escaping.
- `tests/manifest-invariants.sh` — structural manifest checks, including that
  the version is declared exactly once and that the changelog has an entry for
  it.
- GitHub Actions CI running shellcheck, both test scripts, and
  `claude plugin validate` on every pull request.

## [0.6.0] - 2026-07-06

### Added

- Issue creation wired into the `/jira` command, covering create intent, issue
  type, project defaulting, and assignee resolution.
  ([42aecc3](https://github.com/MatthewMaker/lean-atlassian/commit/42aecc3))

### Documented

- Where `createJiraIssue`'s fields actually go: `issueTypeName` rather than
  `issueType`, a bare id in top-level `assignee_account_id`, and
  priority/components/labels/custom fields inside snake_case
  `additional_fields`. Passing one to the wrong home fails silently — the
  create reports success with the fields unset.
  ([3ef6f44](https://github.com/MatthewMaker/lean-atlassian/commit/3ef6f44))
- That a sprint edit made with a cached, trusted `customfield_10020` id needs
  no confirming read. `editJiraIssue` omits the field from its response on
  success, which is a response-shape quirk rather than a failure.
  ([49d7387](https://github.com/MatthewMaker/lean-atlassian/commit/49d7387))

## [0.5.0] - 2026-07-05

### Added

- Summary prefixes map to Jira Components on create. Leading `Token: `
  segments are matched case-insensitively against the project's existing
  Components; every match is added, unmatched prefixes stay in the summary, and
  matched ones are stripped unless `component_prefix_strip: false`.
- Self-maintained Component and People caches in the settings file body, read
  lazily so sessions that never create an issue pay no context for them.
  ([7d471b7](https://github.com/MatthewMaker/lean-atlassian/commit/7d471b7))

## [0.4.0] - 2026-06-22

### Added

- Exhaustive-enumeration mode in the `atlassian-researcher` agent, for requests
  to list or recap *all* matching issues, where the default narrowing would
  silently drop real work.
  ([8bb39b0](https://github.com/MatthewMaker/lean-atlassian/commit/8bb39b0))

### Fixed

- Enumeration read the wrong path out of spilled search JSON. Issues are at
  `.issues.nodes[]`, with paging metadata at `.issues.pageInfo`; cursor paging
  via `nextPageToken` was added.
  ([886811f](https://github.com/MatthewMaker/lean-atlassian/commit/886811f))

## [0.3.0] - 2026-05-25

### Fixed

- Atlassian settings load through a `SessionStart` hook instead of a `!`-command
  injection. The command-bash permission checker rejects injected commands
  containing shell expansion, so `$CLAUDE_CONFIG_DIR` could not be referenced
  from a command or skill body.
  ([288b42b](https://github.com/MatthewMaker/lean-atlassian/commit/288b42b))

## [0.2.0] - 2026-05-25

### Changed

- `cloud_id` is injected into the session rather than read from disk at use
  time, which avoids a permission prompt.
  ([58b8b08](https://github.com/MatthewMaker/lean-atlassian/commit/58b8b08))
- Catalog version synced to `plugin.json`, which had drifted.
  ([2428caf](https://github.com/MatthewMaker/lean-atlassian/commit/2428caf))

## [0.1.1] - 2026-05-01

### Changed

- Broadened the `atlassian-mediation` skill's triggers to cover activity and
  "what changed" questions that imply a Jira or Confluence query.
  ([f4ef48e](https://github.com/MatthewMaker/lean-atlassian/commit/f4ef48e))

## [0.1.0] - 2026-02-26

### Added

- Initial plugin: the `atlassian-mediation` skill, `/jira` and `/confluence`
  commands, and the `atlassian-researcher` agent.
  ([7ddbd3e](https://github.com/MatthewMaker/lean-atlassian/commit/7ddbd3e))
- Restructured as a marketplace-compatible plugin repo with
  `.claude-plugin/marketplace.json`.
  ([a42b7f0](https://github.com/MatthewMaker/lean-atlassian/commit/a42b7f0),
  [690c179](https://github.com/MatthewMaker/lean-atlassian/commit/690c179))
