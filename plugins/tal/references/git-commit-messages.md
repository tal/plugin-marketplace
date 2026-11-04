# Commit message policy

All commit commands use these rules. The final staged diff is authoritative; arguments and conversation supply intent only when they match that diff.

## Subject

- Use `<type>(<scope>): <description>`, omitting `(scope)` when it adds no useful context.
- Follow repository commit conventions when available. Otherwise use a lowercase imperative verb, no trailing period, and aim for a subject within 72 characters without sacrificing clarity.
- Name the concrete behavior or outcome. Avoid vague subjects such as "update logic" or "improve handling".
- Types: `feat`, `fix`, `refactor`, `docs`, `test`, `chore`, `style`, `perf`. Choose the type for the logical change, not each supporting file; generated files bundled with a feature do not make it a `chore`.

## Body and evidence

- Add a body only when it provides context beyond the subject. Explain the reason once; do not require both a why bullet and a `Rationale:` paragraph.
- Describe the trigger, previous behavior, and resulting behavior when useful. Use bullets for distinct details, not a mandatory inventory of files or edits.
- Keep claims grounded in the staged diff, explicit arguments, or conversation. Never invent user requests, incidents, historical intent, measured performance gains, security benefits, or successful tests.
- Infer direct consequences when supported by the code. Ask a focused question only when missing intent materially affects the message; routine changes do not require a rationale interview.
- Wrap prose around 72 characters where practical; do not split URLs or identifiers.
- For incompatible changes, add `!` before the subject's colon and a `BREAKING CHANGE:` footer explaining who is affected and the required migration. Deprecations are not automatically breaking changes.

## Attribution and construction

- Always include `Generated-By: <command> <repository URL>` as a final trailer, using the invoking command and its exact source URL from that command's template. Preserve the full URL; do not replace it with a Markdown link or omit it for short messages.
- Put the entire message inside one quoted heredoc passed to `git commit -F -`. Keep its closing delimiter at column one when executing the shell command. If the message contains the delimiter as a standalone line, choose a different delimiter.
- After committing, inspect `git log -1 --format=full --stat` to verify the saved subject, body, trailers, and changed files. Do not automatically amend a commit if verification finds a discrepancy; report it.

## Examples

A routine change needs no explanatory body:

```text
docs(tal): remove duplicate handoff section

Generated-By: /tal:git:commit:staged https://github.com/tal/plugin-marketplace/tree/main/plugins/tal/commands/git/commit/staged.md
```

A fix benefits from concrete context:

```text
fix(deploy): wait for Portainer redeploys to finish

Portainer can return HTTP 200 while the stack is still deploying.
Immediate verification can therefore report that containers were
not rebuilt.

Poll until the stack reaches Status 1 before checking container IDs.

Generated-By: /tal:git:commit:quick https://github.com/tal/plugin-marketplace/tree/main/plugins/tal/commands/git/commit/quick.md
```
