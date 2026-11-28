# deploy: docker-host target

- New `plugins/tal/skills/deploy/targets/docker-host.md`: rsync the checkout into a directory on an SSH Docker host (e.g. bee1) that the containers bind-mount, then `remote_setup` → `copies` (`--inplace`) → `docker pull` → `docker restart` in `containers` order.
- Per-container `busy_check` (exit 0 idle / 75 busy; `busy_policy: skip|restart`) and `ready_check`; `restart_failure: continue|stop` (default `continue`, since the new code is already on disk).
- Preflight runs `checks`, then re-checks the tree (a check that writes tracked files stops the run), and shows an rsync dry run including every `*deleting` line.
- Verify: `StartedAt` after the restart, healthcheck `healthy`, stable `RestartCount`, optional `health_url`. Busy-skipped containers and stale images make the run **shipped (pending)**. The target never recreates containers.
- Generalized from sort-of's `scripts/deploy.sh`. Corrected assumption: sort-of no longer builds images locally or on bee1. Since `bd7aad9`, CI publishes `ghcr.io/tal/sort-of-media:main`, and the deploy is rsync + pull + restart. Its `deploy.yml` comment about `sort-of-media:local` was out of date.
- Docs: the tal README listed only three targets ("Ships three targets"); it now lists all seven. Root README and `config-mode.md` init signals updated.
- Follow-ups after migrating sort-of onto the target:
  - Added per-container `presence: required|optional`: `deploy.sh` tolerated a missing worker.
  - Added per-container `ready_timeout`: sort-of's heartbeat wait is 60 s, not the shared 5 m `watch_timeout`.
  - A container now maps to an `images` entry by `.Config.Image`.
  - Quoted the image in the example: the unquoted `ghcr.io/…:main` in a flow list fails `check-config.sh`. This was my bug, caught by the migration.
  - Kept on purpose: a `checks` command that rewrites tracked files (sort-of's `sync:projects`) stops the run, so the tag always matches what ships.
