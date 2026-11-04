---
argument-hint: [type] [scope] [rationale]
description: Quickly commit only staged changes with a well-formatted commit message
model: sonnet
context: fork
background: false
allowed-tools: Read, Bash(git commit:*), Bash(git log:*), AskUserQuestion, TodoWrite, TodoRead
---

# Staged Commit

Be concise. Don't overthink. Act fast.

Arguments: $ARGUMENTS

## Current changes

Status:
!`git status --short`

Diff (staged only):
!`git diff --staged`

## Instructions

Read `${CLAUDE_PLUGIN_ROOT}/references/git-commit-messages.md` and follow its shared message policy.

Only the staged diff is being committed; ignore unstaged changes entirely and do NOT stage anything new. Do not run additional commands to read unrelated changes or files.

**If the staged diff is empty, STOP** and tell the user nothing is staged — suggest `/tal:git:commit:quick` if they want to commit everything.

### Step 2: Write and commit the message

Infer type, optional scope, and description from the staged diff. Use provided arguments when consistent with that diff. Follow the shared policy for body length, evidence, rationale questions, and breaking changes. Omit the optional body when the subject is sufficient; always keep the repository-linked attribution.

```bash
git commit -F - <<'COMMIT_MESSAGE'
<type>(<optional-scope>): <concrete description>

<optional body adding useful context; explain why once>

Generated-By: /tal:git:commit:staged https://github.com/tal/plugin-marketplace/tree/main/plugins/tal/commands/git/commit/staged.md
COMMIT_MESSAGE
```

If the commit fails, STOP and report the error.

### Step 3: Verify and report

```bash
git log -1 --format=full --stat
```

Inspect the complete saved message and report any discrepancy. Tell the user the commit succeeded, mention any unstaged changes left behind, and remind them to push when ready.
