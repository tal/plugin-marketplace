---
name: deploy
description: "Release plumbing for repos that have a `.config/deploy.yml` (TestFlight, Fly.io, git-push and other targets): plan, bump commit, immutable build tag, release changelog. Use ONLY when the repo already has `.config/deploy.yml`. Without that file, don't use this skill: follow the project's own deploy scripts and docs. Explicit forms: /deploy, /deploy config, /deploy doctor."
argument-hint: "[target | pipeline | target:channel] [channel] [--dirty] | config [init | add <target> | <change>] | doctor [target[:channel]]"
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/skills/deploy/scripts/setup-status.sh)
---

# Deploy

## 0. Is this project set up?

!`${CLAUDE_PLUGIN_ROOT}/skills/deploy/scripts/setup-status.sh`

(If the line above still shows the command rather than a `deploy_setup=…`
result, run `"${CLAUDE_PLUGIN_ROOT}/skills/deploy/scripts/setup-status.sh"` yourself
before going further. Codex always takes this path.)

- `deploy_setup=configured`: carry on with §1.
- `deploy_setup=not-configured` or `no-repo`, and **the user explicitly invoked
  this skill** this turn (typed `/deploy`, `/tal:deploy` or `$deploy`, with any
  arguments): carry on. `/deploy config init` sets the project up (§11);
  anything else is a best-effort run (§9) or doctor's "no config" answer (§12).
- `deploy_setup=not-configured` or `no-repo`, and **you picked this skill
  yourself** (the user said "deploy this", "ship it", "release" in plain
  words): this skill does not apply. Stop reading it and handle the request
  exactly as if it weren't installed: use the project's own deploy scripts,
  `package.json`/`Makefile` targets, CI config, README and `AGENTS.md`. Don't
  mention this skill, don't suggest `/deploy`, and don't offer to set up
  `.config/deploy.yml`.

## How this skill is laid out

Generic release plumbing. Everything about a particular destination lives in
`targets/<target>.md`. This file never learns how a destination works: if a
step here starts to need a target-specific `if`, move it into the target file.

`$S` below means `${CLAUDE_PLUGIN_ROOT}/skills/deploy/scripts`. Scripts print
`key=value` lines on stdout and explain refusals on stderr.

**Read-only questions** ("what's new since the last build?", "what did
external last get?"): resolve the target and channel (§3), run
`since-last-tag.sh` (§5) and answer. Don't plan, bump or deploy.

**Config edits** (`/deploy config …`, "add a staging channel", "set up
deploys for this repo"): go to §11. Nothing deploys.

**Doctor** (`/deploy doctor`, "is this ready to deploy?", "are the certs
OK?"): go to §12. Read-only.

## 1. Parse the request

Arguments: `$ARGUMENTS`

```
/deploy [<target> | <pipeline> | <target>:<channel>] [<channel>] [--dirty] [--<key> <value>]
/deploy config [init | add <target> [<channel> …] | <plain words>]
/deploy doctor [<target> | <target>:<channel>]
```

- Plain words work the same way: "deploy testflight internal even though it's dirty".
- `--<key> <value>` overrides one `deploy.yml` key for this run only, e.g. `--unpushed_policy refuse`.
- `--dirty`, or plainly saying to deploy anyway on a dirty tree, is the **only**
  way to allow a dirty tree. It is never a `deploy.yml` key and never carries
  over to the next run.

## 2. Load the config

```bash
"$S/check-config.sh" --format json
```

It reads `$(git rev-parse --show-toplevel)/.config/deploy.yml` and prints the
parsed `config`, the `targets` with their channels, the `pipelines`, and any
`errors` / `warnings`. `status=missing` is fine: no targets are configured.
`status=invalid` (exit 1): stop, list the errors, and offer to fix them in
config mode (§11). Exit 2 means there's no YAML parser (`ruby` or `python3`
with PyYAML); read the file yourself and apply the same checks.

Generic keys. All are optional, and the defaults live here, not in the file:

| Key | Default | Meaning |
|---|---|---|
| `branch` | the remote's default branch (`git symbolic-ref --short refs/remotes/origin/HEAD`, minus `origin/`) | Deploys must come from this branch |
| `version_scheme` | the target file's **Default `version_scheme`** line, else `timestamp-dotted` | `timestamp-dotted` (`YYYY.M.D.H.MM`) / `semver` / `git-sha` |
| `tag_pattern` | `builds/{target}/{channel}/{version}` | Annotated tag name |
| `bump_commit` | `chore(build): ship {version} [{channel}]` | Bump commit subject |
| `bump_trailers` | `["Deploy-Target: {target}", "Deploy-Channel: {channel}"]` | Bump commit trailers (greppable) |
| `changelog_dir` | `changelog/` | Where release logs go |
| `changelog_pattern` | `{date}_{target}-release-{version}.md` | `{date}` = `YYYY-MM-DD` |
| `changelog_commit` | `docs: log {target} release {version} ({channel})` | Changelog commit subject |
| `release_notes_source` | `{include: [feat, fix, perf], exclude: [chore, docs, test, ci, build, style, refactor, design]}` | Conventional-commit types that count as user-facing |
| `unpushed_policy` | `push` | `push` / `ask` / `refuse` |
| `confirm_before` | `[]` | Extra gates by step name. Generic steps: `push`, `bump-commit`, `pre_ship`, `ship`, `pre_tag`, `tag` (the hook gates are spelled like their `hooks` keys). Targets name their own in their **Gate names** line (e.g. `upload`). `check-config.sh` rejects any other name |
| `pipelines` | none | `name: ["target:channel", …]` (quote the steps in a flow list; Ruby's YAML rejects an unquoted `:` there), see §8 |
| `hooks` | none | `{preflight: [...], pre_ship: [...], pre_tag: [...]}`: shell commands run at fixed points of the run, see **Hooks** in §6. Each hook's list is resolved on its own: a channel's list replaces the block's, which replaces the top level's; `[]` clears it |
| `hook_timeout` | `10m` | How long each hook command may run: a number plus `s`, `m` or `h` |

**Every other top-level key is a target block.** The key is the target name,
and having a block is what makes a target configured. A target block holds:

- `channels`: a list (`[internal, external]`) or a map
  (`staging: {project_ref: …}`), in promotion order. Map values merge over the
  block for that channel. No `channels` means the channels in the target
  file's **Channels** line (e.g. `internal`, `external`); a target with neither
  has one channel named `default`. The same applies to a target file with no block.
- Overrides of any generic key (e.g. a block-level `version_scheme`).
- The target's own keys, as listed under **Required keys** in its target file.

Secrets never go in the file: env var **names** and key **paths** only.

Config errors, all caught by `check-config.sh`: a pipeline with the same name
as a target block; a pipeline step that doesn't name a target block and one of
its channels; a target or pipeline named `config` or `doctor` (reserved for
§11 and §12); a
boolean, a `dirty` key, or a secret anywhere in the file. Pipelines never run
best-effort targets (§9).

Minimal file:

```yaml
testflight:
  app_id: "1234567890"
  # …the rest of the Required keys from targets/testflight.md
  channels:
    internal:
      beta_groups: [{name: App Store Connect Users, id: <uuid>, kind: internal}]
    external:
      beta_groups: [{name: Public Beta, id: <uuid>, kind: external}]
```

## 3. Resolve target and channel

First word, checked in this order:

0. `config` → config mode (§11). `doctor` → doctor (§12).
1. A pipeline name → pipeline run (§8).
2. A target block → that target. `<target>:<channel>` sets both.
3. A `targets/<name>.md` with no block → that target. Its required keys will be
   missing, so ask for them (§4).
4. A word that is a channel in exactly one target block (e.g. `/deploy internal`
   when only `testflight` has an `internal` channel) → that target and channel.
5. Anything else → **best-effort target** (§9).

No target given: with exactly one target block and no pipelines, use it.
Otherwise ask with AskUserQuestion. The options are the target blocks plus
pipelines (or, with no `deploy.yml`, the shipped `targets/*.md`), and "Other"
covers anything past four.

Channel: if given, it must be one of the target's channels, or stop and list
them. If not given: one channel → use it; several → ask with the target's
channels as options.

No AskUserQuestion tool (e.g. Codex): ask the same question in plain text and wait.

## 4. Load the target file

Read `targets/<target>.md` from this skill's directory. Every target file has
the same headings: **Required keys, Setup, Doctor, Version bump, Preflight,
Ship, Verify, Rollback, Notes / landmines**. A target can add a **Hook env** section
naming extra env vars its hooks get (§6 Hooks). **Setup** says where each key can
be found, and config mode (§11) uses it. **Doctor** is the target's standing
readiness check (§12).

Check every required key against the merged block + channel values. If one is
missing, look it up the way **Setup** says, then ask, offering what it found.
Never silently default. Offer to write the answers into `.config/deploy.yml`
at the end of the run (§11).

## 5. Resolve the plan, then confirm

This section decides the whole run before anything ships. It is read-only
except for one thing: a `preflight` hook may commit a file it regenerated
(step 2). If the run then stops here or you Cancel, say which hook commits
were made and that they're left in place, unpushed. Never reset them.

1. **Repo state:** `"$S/verify-clean-tree.sh" --branch <branch>`
2. **Target Preflight:** run the target file's **Preflight** checks now. They
   can stop the run, add lines to the plan (e.g. certificate headroom), or
   **declare a promotion run** (below).
   Then the **`preflight` hooks** (§6 Hooks). They run before the plan, so
   they're for checks (tests, type check, probes) and for regenerating
   tracked files. A hook that regenerates a file commits it itself, and only
   that file. Record `HEAD` and the step 1 result before the hooks. If `HEAD`
   moved, re-run step 1 and list the new commits in the plan as
   `Hook commits`. Steps 3–4 run after the hooks, so the version and What's
   New include those commits. Exception: on a promotion run, nothing new is
   built, so a hook commit is **not** part of this release. The plan marks it
   `Hook commits (not shipped by this promotion: goes out with the next build)`.
3. **Version.** New builds:
   `"$S/build-id.sh" --scheme <version_scheme> --target <target> --tag-pattern '<tag_pattern>'`.
   For a promotion run, the version is the promoted artifact's version.
4. **What's New.**
   `"$S/since-last-tag.sh" --target <target> --channel <channel> --tag-pattern '<tag_pattern>' --include <csv> --exclude <csv>`.
   Add `--head <commit>` for a promotion run. Write the notes now (§7) and show
   them in the plan. That exact text is reused unchanged by Ship (if the target
   pushes notes), the tag and the changelog.

Stop before planning when:

- `branch_status` is `mismatch` or `detached` (exit 2). Say which branch is needed.
- `tree=dirty` (exit 1) and the run isn't `--dirty`. List the `dirty_file`
  lines (raw porcelain, status code included) and say to commit them or re-run
  with `--dirty`.
- `ahead > 0` **before the hooks** and `unpushed_policy` is `refuse`. Hook commits don't count: the run made them itself, like its bump commit. With `upstream=none`, `ahead`
  and `behind` are `-`: say so in the plan, and push later with `git push -u origin <branch>`.
- `build-id.sh` refuses (exit 1). For ordered schemes (`timestamp-dotted`,
  `semver`), a new version must sort above every earlier one, and stderr
  explains why. Two `timestamp-dotted` runs in the same minute collide, so wait
  a minute and re-run. `git-sha` has no ordering check.
- The target's Preflight says to stop.
- A `preflight` hook exits non-zero, or leaves a run that started clean with a
  dirty tree (it wrote tracked files without committing them). Show the
  output or the dirty files.

Then echo the resolved plan:

```
Deploy   testflight → internal            (targets/testflight.md)
Repo     weather-range @ master a1b2c3d
Tree     clean                            ← or: DIRTY, 3 files. UNTAGGED deploy, no bump commit
Push     2 unpushed commits → push first (unpushed_policy: push)
Behind   0
Version  2026.10.11.14.05  (timestamp-dotted; previous 2026.10.6.14.11)
Since    builds/testflight/internal/2026.10.3.14.08: 3 user-facing, 1 unclassified
Steps    push → bump commit → pre_ship hooks → ship → verify → pre_tag hooks → tag builds/testflight/internal/2026.10.11.14.05 → changelog → push
Gates    upload
Preflight  signing identity present; ASC newest build 2026.10.6.14.11
Hooks    preflight: 2 passed (bun test, bunx tsc --noEmit) · pre_ship: scripts/notify.sh · pre_tag: none
Hook commits  b4d5e6f chore(config): sync orca projects catalog   ← only when a preflight hook committed

What's New
- <the notes, exactly as they will ship>
```

Ask with AskUserQuestion: **Deploy as planned?** → Deploy / Cancel. This
confirmation is always required, even on a clean run. Nothing in §6 runs
before it.

## 6. Run

The steps run in this order. A `confirm_before` gate is a yes/no question asked
right before the step it names.

1. **Push** (`push`): if `ahead > 0`, then `git push` under `push`, ask under `ask`. Under `refuse` the only unpushed commits can be hook commits (§5), so ask.
2. **Version bump** (`bump-commit`). Promotion runs skip this step. Dirty
   runs apply the version but skip `release-commit.sh` (below). Otherwise,
   apply the version as the target's **Version bump** section says, then:
   ```bash
   "$S/release-commit.sh" --target <t> --channel <c> --version <v> \
     --subject '<bump_commit>' --trailer '<trailer 1>' --trailer '<trailer 2>' \
     [--expect '<glob from the target file>' …]
   ```
   Exit 3 (`status=nothing-to-commit`) is fine: this target or scheme changed
   no files (e.g. `git-sha`), and the commit to tag is `HEAD`. Exit 1 means the
   change wasn't an isolated bump: `unexpected=` lines name files outside the
   `--expect` globs, or something was already staged. Stop and report. Add any
   commit attribution trailer your harness requires as one more `--trailer`.
3. **`pre_ship` hooks** (Hooks, below). A failure is a failed Ship that
   shipped nothing: skip steps 4–6 and go to step 7 with
   **FAILED: pre_ship hook `<command>`: nothing shipped**.
4. **Ship → Verify** (`ship`, plus the target's own gate names): follow the
   target file. Record the **artifact** (build id, image digest, migration
   list). It goes into the tag and the changelog.
   - **If Ship or Verify fails**, skip steps 5–6 and go straight to steps 7–8
     with the changelog marked **FAILED** and the error. Keep the bump commit
     and never revert it: the next run bumps again, so a version number is
     never reused.
   - A state the target's Verify calls **pending** (e.g. waiting for beta
     review) counts as shipped: tag it, and record the pending state in the
     changelog Status.
5. **`pre_tag` hooks**, after a Verify that passed (or is pending), on every
   run, dirty and promotion runs included: they're the last gate on calling
   the release good. A failure means **no tag**: go to step 7 with
   **FAILED: pre_tag hook `<command>`: shipped but not tagged**. The deploy is
   already live, so say that plainly and point at the target's Rollback.
6. **Tag** (`tag`), on clean runs only. Write the annotation to a temp file:
   ```
   <version> → <target> <channel>
   Artifact: <artifact id(s)>
   Commit: <sha>  Tree: clean

   What's New:
   <notes>
   ```
   ```bash
   "$S/tag.sh" --name <rendered tag_pattern> --commit <bump commit or HEAD> \
     --message-file <file> --remote origin
   ```
   If `tag.sh` refuses (exit 1 dirty tree, exit 2 tag already exists), stop and
   report. Never work around it: no moving, deleting or force-pushing tags, and
   no moving `latest`-style pointer tags. Exit 3 (`pushed=failed`) means the
   local tag exists but the push failed. Keep the tag and retry the push
   command `tag.sh` printed.
7. **Changelog** (§7). Commit only that file:
   `git add <file> && git commit -m '<changelog_commit>' -- <file>`.
8. **Push** the branch: `push` → `git push`; otherwise ask.

### Hooks

`hooks.preflight`, `hooks.pre_ship` and `hooks.pre_tag` are lists of shell
commands, resolved per hook (channel → block → top level, the deepest list
wins, `[]` clears).

| Hook | Runs | A failure means |
|---|---|---|
| `preflight` | §5 step 2, after the target's Preflight, before the plan | Stop before the plan. Nothing shipped. Commits made by earlier hooks stay, and are reported (§5) |
| `pre_ship` | §6 step 3, after the confirmation, push and bump commit, before Ship | FAILED, nothing shipped, no tag |
| `pre_tag` | §6 step 5, after Verify passed or is pending, before the tag | FAILED, shipped but **not tagged** |

- Each command runs from the repo root as `bash -c '<command>'`, in list
  order, with a `hook_timeout` timeout. Run it in the background and wait on
  it when that's longer than the tool's foreground limit. The first non-zero
  exit fails the hook, and the commands after it don't run.
- Environment, every hook: `DEPLOY_HOOK` (`preflight` / `pre_ship` /
  `pre_tag`), `DEPLOY_TARGET`, `DEPLOY_CHANNEL`, `DEPLOY_TREE` (`clean` /
  `dirty`), plus the target file's **Hook env**, if it has one.
  - `pre_ship` and `pre_tag` also get `DEPLOY_VERSION` and `DEPLOY_COMMIT`:
    the commit being shipped (the bump commit, else `HEAD`; on a promotion
    run, the promoted artifact's commit).
  - `pre_tag` also gets `DEPLOY_ARTIFACT` (the artifact id(s),
    space-separated) and `DEPLOY_TAG` (the rendered tag name, empty on dirty
    runs).
  - `preflight` hooks get **no** `DEPLOY_VERSION` or `DEPLOY_COMMIT`: neither
    exists yet, and a hook may move `HEAD`. Don't run `build-id.sh` early to
    fill them in.
- Tee each command's output to `$TMPDIR/deploy-<target>-<channel>-<hook>.log`
  and use `${PIPESTATUS[0]}`. On failure, the last 30 lines go in the changelog.
  Lines starting with `WARNING` from a passing hook go into Pipeline notes,
  verbatim.
- `preflight` hooks must leave the tree as clean as they found it. A hook may
  regenerate a tracked file and **commit it itself** (`git commit -m '<subject>' -- <file>`,
  that file only, never `git add -A`). That commit ships, gets tagged and is
  shown in the plan before the confirmation. A change left uncommitted stops
  the run (§5): the tag must match what ships. On a dirty run, a hook should
  still commit only its own file.
- `pre_ship` and `pre_tag` can have side effects outside the repo (a
  migration, a smoke test, a notification), but **never in it**. Record
  `HEAD` and `git status --porcelain` before each of them. If either has
  changed afterwards (a commit, or a file written), the hook **failed**, with
  that hook's failure meaning from the table above. Say what changed and
  leave it in place. Gate them with `confirm_before: [pre_ship]` /
  `[pre_tag]` when they're irreversible.
- Pipelines: see §8 for when each step's `preflight` hooks run. `pre_ship`
  and `pre_tag` run inside their own step. Best-effort targets (§9) run
  hooks too.
- Hooks never touch tags or rewrite history. The tag rules in §10 apply to
  them as well.

### Dirty runs (`--dirty`)

- The plan says `Tree: DIRTY, N files` and that the deploy is **untagged**.
  It needs the same confirmation as any other run.
- Before touching anything, capture `git rev-parse HEAD` and `git diff --stat`.
- **No bump commit.** Only `release-commit.sh` is skipped. The version still
  comes from `build-id.sh` and is still applied the way the target's Version
  bump section says, so the build carries it. Commit nothing. After Verify (or
  on failure), `git restore` every file the bump changed that was clean before
  the run, and leave files that already had edits alone.
- **No tag.** `tag.sh` is not called.
- The changelog entry is marked **UNTAGGED: dirty tree** and records the
  starting `HEAD` sha and the `git diff --stat`. It is the only trail a dirty
  deploy leaves.

### Promotion runs

When the target's Preflight declares that this run re-points an artifact that
was already built (e.g. TestFlight internal → external). The version and What's
New are already computed for it in §5:

- Skip the version bump and the build.
- The version is that artifact's version.
- Tag the commit the artifact was built from (`git rev-list -n1 <earlier tag>`).
- What's New was computed in §5 with `--head <that commit>`.

## 7. Release changelog

Path: `<changelog_dir>/<changelog_pattern>`. Never overwrite an existing file;
append `-2`, `-3`, … instead.

```markdown
# <target> release <version> (<channel>)

| Field | Value |
|---|---|
| Version | <version> (plus a marketing version if the target has one) |
| Channel | <channel> (<groups / environment / stack>) |
| Artifact | <artifact ids> |
| Bump commit / tag | <sha> / <tag>, or "none (UNTAGGED: dirty tree)" |
| Previous <channel> release | <version from the base tag, or none> |
| Status | shipped / shipped (pending: <state>) / FAILED: <error> / UNTAGGED: dirty tree |

## What's New
<the notes>

## Pipeline notes
- Surprises, workarounds, anything the next run should know.
```

Dirty runs add a `## Dirty tree` section with the starting `HEAD` sha and the
`git diff --stat`.

**What's New** is written in §5, before the plan, from `since-last-tag.sh`. Keep the `included` commits,
judge each `unclassified` one (keep only what users will notice), and rewrite
each kept commit as one plain sentence about what the user will notice, not
the implementation. If `base_status` is `twin` or `unrelated`, say so in
Pipeline notes: history was rewritten under the old tag. The old tag stays
where it is. The What's New text must be **identical** in the tag annotation,
in the destination (when the target pushes notes) and in the changelog.

## 8. Pipelines

`/deploy <pipeline>` runs each `target:channel` step in order, each as a full
deploy with its own bump, tag and changelog.

- One plan covering every step, and one confirmation.
- §5 for a pipeline: step 1 and each step's target Preflight, then **every
  step's `preflight` hooks**, in step order, then steps 3–4 for each step. So
  every hook commit exists before any version or What's New is computed, and
  all of them are in the one plan. The first step that ships them lists them
  in its What's New.
- Commits made by earlier steps don't count as "unpushed" for later steps.
- `--dirty` applies to every step.
- Stop at the first failure. Report which steps ran and which didn't.

## 9. Best-effort targets

When a target has no block and no `targets/<name>.md`:

- The plan says `Target <name>: no target file, best effort`.
- Work out Preflight / Ship / Verify from the repo (scripts, CI config,
  Dockerfiles, README) and the tool's own docs. Ask for missing values. Put the
  exact commands in the plan before confirming, and gate every irreversible
  command individually.
- The plumbing is unchanged: clean-tree check, bump (usually exit 3), tag, changelog.
- After the run, ask whether to save what worked:
  - a new `targets/<name>.md`, with the headings from §4, written to the plugin
    **source** (`~/Projects/plugin-marketplace/plugins/tal/skills/deploy/targets/`;
    ask where it is if that path doesn't exist). Never write into the installed
    plugin cache.
  - a `<name>:` block in this repo's `.config/deploy.yml`, written the
    config-mode way (§11).

## 10. Rules

- Tags are immutable. Never move, delete or force-push one, and don't add a
  moving `latest` tag.
- No tag without a clean tree. `tag.sh` enforces this itself.
- `--dirty` is per-run only and never goes into `deploy.yml`.
- Policy keys are string enums, never booleans.
- Rollback is the target's **Rollback** section. The previous
  `builds/<target>/<channel>/*` tag is the index of what to go back to.
- Show the plan before any action, and put gates in front of irreversible steps.

## 11. Config mode

`/deploy config …`, or plain words that are clearly about the file, set up or
change `.config/deploy.yml`. Follow `references/config-mode.md` (in this
skill's directory). In short: load with `check-config.sh` → work out the change,
filling target keys from the target file's **Setup** → show it and confirm →
edit the file in place, keeping comments → validate → offer a commit with only
that file. Config mode never deploys, tags or pushes.

## 12. Doctor

`/deploy doctor [<target>[:<channel>]]` checks whether each configured target
could deploy right now, without deploying. It never builds, uploads, tags,
commits, edits `deploy.yml`, or creates anything (no certificates, profiles,
apps or groups). Network calls are GETs only. With no target, check every
target block.

1. **Config:** `"$S/check-config.sh"`. A missing file → say so, offer
   `/deploy config init`, and stop. Errors → ❌ each one and keep going with
   the blocks that parsed.
2. **Repo:**
   - `git`, `jq` and `curl` exist.
   - `branch` exists locally and on `origin`, and has an upstream.
   - `"$S/verify-clean-tree.sh" --branch <branch>`, reported as info: a dirty
     tree or the wrong branch blocks a deploy, but it's easy to fix.
   - `changelog_dir` exists (⚠️ if not; the first run creates it).
   - Every resolved hook command: its first word resolves (`command -v`, or
     an executable repo file) → else ❌; a repo shell script passes `bash -n`
     → else ❌. Doctor never runs hooks.
3. **Keys, per target and channel**, read from the target file after merging
   block and channel values:
   - a missing **Required key** → ❌
   - a value outside its table's enum → ❌
   - a key that's in neither the target file's tables nor §2 → ⚠️ (probably
     a typo)
4. **The target's Doctor section:** run every check in it.
5. **Report:** one table per target: Check | Result (✅ / ⚠️ / ❌) | Detail.
   Then a verdict per `target:channel`: `ready`, `ready-with-warnings` or
   `blocked`. Pipelines get the worst verdict of their steps.
6. **Fixes:**
   - Key problems → offer config mode (§11) with the fixes filled in.
   - Anything outside the repo (certificates, profiles, ASC groups, Fly apps,
     auth) → say exactly what to do and where. Don't do it from doctor.
