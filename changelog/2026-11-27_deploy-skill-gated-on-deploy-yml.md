# deploy skill: model-invocable only where `.config/deploy.yml` exists

## What changed

| File | Change |
|---|---|
| `plugins/tal/skills/deploy/SKILL.md` | Removed `disable-model-invocation: true`. New description says to use the skill ONLY when the repo has `.config/deploy.yml`. New §0 injects `setup-status.sh` via `` !`…` `` and branches on it. `allowed-tools` pre-approves that one script so the injection doesn't prompt. |
| `plugins/tal/skills/deploy/scripts/setup-status.sh` | New. Prints `deploy_setup=configured\|not-configured\|no-repo` plus the config path. Always exits 0. |
| `plugins/tal/skills/deploy/agents/openai.yaml` | `allow_implicit_invocation: true` for Codex. Codex has no `` !`…` `` injection, so §0 tells it to run the script itself. |
| `plugins/tal/AGENTS.md`, `plugins/tal/README.md` | `deploy` moved from explicit-only to a new "gated" category; README documents the gate and the new script. |

## Behaviour

- Repo has `.config/deploy.yml` → the skill can fire on "deploy this" just like before the explicit-only change.
- Repo doesn't have one, and Claude picked the skill itself → it drops the skill and handles the request as if it weren't installed (the project's own scripts, CI, README, AGENTS.md). It doesn't mention `/deploy` or offer setup.
- Explicit `/deploy …` / `/tal:deploy …` / `$deploy …` → works everywhere, so `/deploy config init` still sets up a new repo and best-effort runs still work.

## Why not settings

- `skillOverrides` doesn't apply to plugin skills.
- Per-project deny rules are the wrong way round: every project that *hasn't* set up deploy would need one.

## Notes

- "Set up" = the file exists, even if it's invalid (config mode can fix an invalid file).
- No version bump: neither the tal manifests nor the marketplace entry carry a `version`.

## Follow-up: `/tal:init` updated for the gate

- **Bug found:** the block `/tal:init` writes said every tal command is "explicit-only: an agent can't start them itself". That stopped being true for `deploy` in configured repos.
- `skills/init/SKILL.md`: the intro and §2 now describe `deploy` as gated. It keeps both catalog rows: configured repos still need the mapping from project names to commands, and in unconfigured repos the row is the only pointer, because the skill hides itself there.
- §4 block template: opens with "Most are explicit-only". When configured-deploy rows are present, it adds two lines saying the deploy skill can also start on its own there.
- Regenerated this repo's root `AGENTS.md` block to match. `plugins/tal/AGENTS.md`'s catalog rule now covers gated skills too.
