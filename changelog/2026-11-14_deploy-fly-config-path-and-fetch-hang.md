# deploy: fly `-c` resolves against `working_dir`; SSH fetch hang note

Found by a retro of sport-range sessions. Two deploys failed with `config file not found at specified path: coach/fly.toml (also tried: coach/fly.toml/fly.toml)`.

## What was wrong
| Where in `targets/fly.md` | Said | Reality |
|---|---|---|
| Ship | "`working_dir` and `config` are both repo-relative", command used `-c <config>` | Given a `WORKING_DIRECTORY`, flyctl resolves a relative `-c` against it, so `fly deploy coach -c coach/fly.toml` looks in `coach/coach/` |
| Doctor step 5, Notes | Hedged that flyctl's help doesn't say what `-c` does to the build context | `-c` doesn't move the build context, and its path is relative to `working_dir` |
| (missing) | — | SSH `git fetch` can hang; macOS has no GNU `timeout` |

The 2026-10-18 `working_dir` change introduced this. It flagged the `-c` behaviour as untested.

## Changes
- Ship's command is now `-c "$PWD/<config>"`, and the text explains why. Commands without a working dir (validate, promotion, rollback) keep repo-relative `-c`.
- Doctor step 5 and the landmine no longer hedge. A new landmine gives the exact error and both fixes (absolute path, or a path relative to `working_dir`).
- New landmines: when SSH `git fetch` hangs, use the HTTPS `insteadOf` fallback and then `verify-clean-tree.sh --no-fetch`. To bound a command, use `perl -e 'alarm shift; exec @ARGV' <secs> <cmd>` (exit 142, checked).
- No script builds the fly command (it's doc-only), so no code changed.

## Not verified
- The `-c` resolution comes from the session error output. It wasn't re-run against flyctl here.
