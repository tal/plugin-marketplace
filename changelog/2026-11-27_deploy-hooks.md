# deploy: preflight / pre_ship / pre_tag hooks

- New generic `deploy.yml` keys `hooks: {preflight, pre_ship, pre_tag}` (lists of shell commands) and `hook_timeout` (default `10m`). Each hook is resolved on its own: channel → block → top level, the deepest list wins, and `[]` clears it.
- `preflight` runs in SKILL.md §5 after the target's Preflight, before the plan. A failure stops the run.
  - A hook may regenerate a tracked file and commit it itself (that file only). The new commits appear in the plan as `Hook commits`, and the version and What's New are worked out after the hooks, so they include them.
  - Anything a hook leaves uncommitted stops the run.
- `pre_ship` runs after the confirmation and bump commit, before Ship. A failure means FAILED with nothing shipped.
- `pre_tag` runs after Verify passes (or is pending), on dirty and promotion runs too. A failure means no tag and FAILED: shipped but not tagged.
- §6 steps are renumbered 1–8. `confirm_before` gains `pre-ship` / `pre-tag`. Doctor checks that each hook command resolves and that repo shell scripts pass `bash -n`; it never runs hooks.
- Hooks get `DEPLOY_HOOK/TARGET/CHANNEL/VERSION/COMMIT/TREE`, plus `DEPLOY_ARTIFACT/TAG` for `pre_tag`, plus a target's optional **Hook env** section. docker-host's is `DEPLOY_HOST/DEST`.
- `check-config.sh`: `hooks` and `hook_timeout` are generic keys. Without that, a top-level `hooks:` map would have been read as a target block. It validates `hooks` at any depth: only the three names, each a list of strings. Tested by hand against good and bad fixtures.
- docker-host: removed its `checks` key in favour of `hooks.preflight` (one mechanism). sort-of is migrated, and its Orca catalog sync is now a preflight hook that commits the catalog.

## Adversarial review fixes (same day)

- `preflight` hooks no longer get `DEPLOY_VERSION` / `DEPLOY_COMMIT`. Neither exists yet, and a hook can move `HEAD`, so an early `build-id.sh` would name a commit that isn't the one that ships. `pre_ship` / `pre_tag` get both: the bump commit, else `HEAD`, or the artifact's commit on a promotion.
- §5 is no longer called read-only without exceptions: hook commits are the one exception. A run that stops or is cancelled after a hook committed reports those commits and leaves them in place, unpushed, never reset. `unpushed_policy: refuse` only counts commits from before the hooks; before this fix, a hook commit blocked every `refuse` run.
- Pipelines: every step's `preflight` hooks run before the single plan, then each step's version and What's New are computed. Before, "hooks run with their step" contradicted "one plan, one confirmation".
- Promotion runs: a hook commit isn't part of the promoted artifact. The plan now says so, instead of claiming it ships.
- `pre_ship` / `pre_tag` must not change the repo. `HEAD` and porcelain are compared before and after, and any change fails that hook. Before, a file written by `pre_tag` made `tag.sh` refuse with no defined outcome, and a `pre_ship` commit shipped untagged.
- The gate names are now `pre_ship` / `pre_tag`, spelled like the hook keys. `check-config.sh` now validates `confirm_before` (generic steps plus each target file's **Gate names** line, with a did-you-mean hint) and the `hook_timeout` format. Before, `confirm_before: [pre_ship]` validated clean while the gate was really `pre-ship`, so it never fired.
- `check-config.sh` only checks `hooks` / `hook_timeout` / `confirm_before` at the top level, in target blocks and in channel maps. Before, a pipeline or channel named `hooks` was wrongly rejected.
- Pre-existing, fixed while here: SKILL.md §2 now says a target file's **Default `version_scheme`** wins over `timestamp-dotted`, as every target file already assumed.
