# Commit message generation and construction

- Share message-writing rules across atomic, quick, and staged commits: concrete subjects, optional scopes and bodies, evidence-backed rationale explained once, and explicit compatibility-break details.
- Replace command-substitution message construction with `git commit -F -` and a quoted heredoc. Every command retains its exact repository source URL in a `Generated-By:` trailer.
- Inspect quick commits after staging so messages cover the final index, including new files. Verify the complete saved message and changed files for all three commands.
- Update command documentation and examples to match the shared policy, including the Sonnet model and partial-staging helper.
