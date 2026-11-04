---
argument-hint: [type] [scope] [rationale]
description: Quickly commit all changes with a well-formatted commit message
model: sonnet
context: fork
background: false
allowed-tools: Read, Bash(git add:*), Bash(git diff:*), Bash(git commit:*), Bash(git log:*), AskUserQuestion, TodoWrite, TodoRead
---

# Quick Commit

Be concise. Don't overthink. Act fast.

Arguments: $ARGUMENTS

## Current changes

Status:
!`git status --short`

Diff (unstaged + staged):
!`git diff`
!`git diff --staged`

## Instructions

Read `${CLAUDE_PLUGIN_ROOT}/references/git-commit-messages.md` and follow its shared message policy.

The initial diffs are preliminary: they omit untracked file contents and may contain overlapping staged/unstaged edits. Stage first and use the final index as the source of truth.

### Step 1: Stage and inspect

```bash
git add -A && git diff --cached
```

If staging fails, STOP and report the error. If the staged diff is empty, STOP and report that there is nothing to commit. Inspect all staged changes, including new files. Do not read unrelated files.

### Step 2: Write and commit the message

Infer type, optional scope, and description from the staged diff. Use provided arguments when consistent with that diff. Follow the shared policy for body length, evidence, rationale questions, and breaking changes. Omit the optional body when the subject is sufficient; always keep the repository-linked attribution.

```bash
git commit -F - <<'COMMIT_MESSAGE'
<type>(<optional-scope>): <concrete description>

<optional body adding useful context; explain why once>

Generated-By: /tal:git:commit:quick https://github.com/tal/plugin-marketplace/tree/main/plugins/tal/commands/git/commit/quick.md
COMMIT_MESSAGE
```

If the commit fails, STOP and report the error.

### Step 3: Verify and report

```bash
git log -1 --format=full --stat
```

Inspect the complete saved message and report any discrepancy. Tell the user the commit succeeded and remind them to push when ready.
