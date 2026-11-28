# Target: docker-host

Deploys to a Docker host you reach over SSH (e.g. `bee1`) when the containers
**bind-mount the app's source** from a directory on that host. This target
rsyncs the checkout into that directory, optionally pulls fresh images, and
restarts the containers in a set order. The compose file itself lives
somewhere else (Portainer, a sibling infra repo) and this target never edits it
or recreates containers.

- **Channels:** none by default. Define them in the block (e.g. `staging`,
  `production`). `host`, `dest` and `containers` can be set per channel.
- **Gate names** for `confirm_before`: `sync`, `restart`, `rollback`.
- **Artifact:** the commit sha that was synced, plus each restarted
  container's image id and new `StartedAt`.
- **Default `version_scheme`:** `git-sha`. Nothing in the repo changes, so the
  bump is a no-op (`release-commit.sh` exit 3) and the tag goes on `HEAD`.

## Required keys

| Key | Example | Notes |
|---|---|---|
| `host` | `bee1` | SSH destination (an `~/.ssh/config` alias or `user@host`). Can be set per channel |
| `dest` | `/portainer/Files/AppData/Config/sort-of/app` | Directory on the host that the containers bind-mount. rsync target. Can be set per channel |
| `containers` | `[sort-of-media, sort-of]` | Containers to restart, **in this order**. Each entry is a name, or a map `{name, busy_check, ready_check}` (below) |

Optional:

| Key | Default | Notes |
|---|---|---|
| `source` | `./` | Repo-relative directory to sync. The trailing `/` matters: the directory's *contents* go into `dest` |
| `exclude` | `[.git, node_modules, .env, .env.local]` | rsync `--exclude` patterns. Setting it **replaces** the default list, so repeat the defaults you still want. Exclude runtime state in `dest` (e.g. `data`) or `--delete` wipes it |
| `sync_delete` | `delete` | `delete` / `keep`. `delete` passes `--delete`, so files removed from the repo disappear from `dest` |
| `remote_setup` | none | Repo-relative script, run on the host as `ssh <host> bash -s -- <dest> < <script>` after the sync and before any restart (create bind-mount sources, write settings). Must be idempotent |
| `copies` | none | List of `{from, to}`: extra files from outside the repo (`from` may use `$HOME`). `to` is absolute, or relative to `dest` (`../media-work/CLAUDE.md`). A missing `from` is skipped with a note |
| `images` | none | Images to `docker pull` on the host before the restarts. A failed pull is a WARNING, not a failure |
| `busy_policy` | `skip` | `skip` / `restart`. What to do when a container's `busy_check` says it's busy. Override for one run with `--busy_policy restart` |
| `restart_failure` | `continue` | `continue` / `stop`. Whether a failed restart stops the containers after it. See Notes for why `continue` is the default |
| `health_url` (per channel) | none | Polled in Verify. Expects a 2xx |
| `watch_timeout` | `5m` | How long Verify waits for containers, `ready_check` and `health_url` |

Per-container map keys:

| Key | Notes |
|---|---|
| `name` | Container name, as in `docker ps` |
| `busy_check` | Repo-relative script, run on the host as `ssh <host> bash -s -- <name> < <script>` right before this container's restart. Exit 0 = idle (restart it), exit 75 = busy (apply `busy_policy`). Any other exit is treated as busy, with a WARNING: never kill work because a check was unsure |
| `ready_check` | Repo-relative script, run on the host as `ssh <host> bash -s -- <name> <restart epoch> < <script>`, polled every 5 s up to `ready_timeout` after the restart. Exit 0 = ready. Use it when "running" isn't enough (e.g. a worker's first fresh heartbeat) |
| `ready_timeout` | Default `watch_timeout`. How long to poll `ready_check` (e.g. `60s`) |
| `presence` | `required` (default) / `optional`. `optional`: a missing container is a NOTE, not ❌: it's skipped and the others still restart (e.g. a worker the stack hasn't created yet) |

Tests, type checks and probes that used to run before a sync go in the
generic `hooks.preflight` (SKILL.md §6 Hooks), not in this block.

## Hook env

Hooks (SKILL.md §6 Hooks) also get `DEPLOY_HOST` and `DEPLOY_DEST`, so a hook
can `ssh "$DEPLOY_HOST" …` without repeating the host.

```yaml
docker-host:
  host: bee1
  dest: /portainer/Files/AppData/Config/my-app/app
  exclude: [.git, node_modules, .env, .env.local, data]
  hooks:
    preflight: [bun test, bunx tsc --noEmit]
  remote_setup: scripts/deploy-remote-setup.sh
  images: ["ghcr.io/me/my-app-worker:main"]   # quoted: Ruby's YAML rejects an unquoted `:` in a flow list
  containers:
    - name: my-app-worker
      busy_check: scripts/worker-busy.sh
    - my-app
  channels:
    production:
      health_url: https://app.example.com/health
```

## Setup

Used by config mode (SKILL.md §11) to fill the block. All read-only.

| Key | Where to find it |
|---|---|
| `host`, `dest` | The repo's existing deploy script (`rsync … "$HOST:$DEST/"`, `${…_HOST:-bee1}`), README deploy section, `AGENTS.md`. Confirm with `ssh <host> docker inspect -f '{{json .Mounts}}' <container>`: `dest` is a mount `Source` (or the parent of one) |
| `containers` | `ssh <host> docker ps --format '{{.Names}}'` filtered to the ones whose mounts include `dest`. Order: the existing script's restart order; otherwise ask. Dependencies first (a worker before the app that queues work for it) |
| `exclude` | The existing script's `--exclude` list, plus anything under `dest` that the app writes at runtime (`ssh <host> ls -la <dest>` against `git ls-files`) |
| `hooks.preflight` | The existing script's pre-sync steps (`bun test`, `tsc`, lint, probes). A step that **writes tracked files** goes in a wrapper that commits just that file (SKILL.md §6 Hooks) |
| `remote_setup`, `busy_check`, `ready_check` | Pieces of the existing script that run on the host (`ssh "$HOST" bash -s <<'EOF'`). Offer to extract them into `scripts/` so the script and this target share one copy |
| `copies` | The existing script's extra `rsync`/`scp` of files from outside the repo |
| `images` | `docker pull` lines in the existing script, or the compose `image:` of a container whose code is bind-mounted but whose packages come from CI |
| `health_url` | README / reverse-proxy config for the public URL, plus a cheap health route. Probe it once; it must answer 2xx **without** a login. Ask before adding it |

## Doctor

Used by `/deploy doctor` (SKILL.md §12). Read-only: no sync, no restart, no
pull, and `remote_setup` is never run.

1. **SSH:** `ssh -o BatchMode=yes -o ConnectTimeout=10 <host> true` → else ❌.
2. **Docker:** `ssh <host> docker version --format '{{.Server.Version}}'` works
   without sudo → else ❌.
3. **rsync:** present locally and on the host (`ssh <host> command -v rsync`) → else ❌.
4. **Dest:** `ssh <host> 'test -d <dest> && test -w <dest>'` → else ❌.
5. **Containers:** for each, `docker inspect -f '{{.State.Status}} {{.RestartCount}} {{.Image}}'`.
   Missing → ❌ (`presence: optional` → info). Not `running` → ⚠️. A high `RestartCount` → ⚠️.
6. **Mounts:** each container has a bind mount whose `Source` is `dest`, under
   it, or its parent → else ⚠️: restarting it won't pick up the synced code.
7. **Scripts:** `remote_setup`, `busy_check`, `ready_check` exist and pass
   `bash -n` → else ❌. (Hook commands are checked by SKILL.md §12.)
8. **Copies:** each `from` exists → else ⚠️ (it will be skipped).
9. **Images:** for each image, compare `docker image inspect -f '{{.Id}}'` on
   the host with the `.Image` of the containers that use it (a container
   uses an `images` entry when its `.Config.Image` equals that string). A container on an
   older image → ⚠️: it needs a recreate (Notes), which this target never does.
10. **Busy:** run each `busy_check` (it must be read-only) and report idle / busy as info.
11. **Health:** `health_url` returns 2xx now → else ⚠️.

## Version bump

None. Use `git-sha` (the default).

Dirty runs are allowed but stay **untagged** (SKILL.md §6): rsync ships the
working tree, so the dirty files and any untracked files that aren't excluded
ship too. Say so in the plan.

## Preflight

1. **Host:** Doctor 1–5 and 7. Any ❌ stops the run.
2. **Hooks come after this section:** the generic `preflight` hooks run once
   this Preflight is done (SKILL.md §5 step 2). A file a hook commits isn't in
   step 3's preview, but it is listed under `Hook commits` in the plan.
3. **Sync preview:** dry run with the real flags:
   ```bash
   rsync -azn --itemize-changes [--delete] --exclude <each> <source> "<host>:<dest>/"
   ```
   Put the count of changed files in the plan, and list every `*deleting`
   line. Deleting something that looks like runtime state (a database, an
   uploads dir) → ask before going on and suggest adding it to `exclude`.
4. **Busy:** run each `busy_check` now. A busy container goes in the plan as
   "busy: would be skipped" (`busy_policy: skip`) or "busy: restart will kill
   its work" (`restart`).
5. **Baseline:** record each container's `Id`, `Image`, `State.StartedAt` and
   `RestartCount`:
   ```bash
   ssh <host> docker inspect -f '{{.Name}} {{.Id}} {{.Image}} {{.State.StartedAt}} {{.RestartCount}}' <names…>
   ```
6. **Images:** list the images to pull and any container already on an older
   image (Doctor 9).
7. **Plan line:** `Steps … ship (sync → setup → copies → pull → restart <a> → <b>) → verify …`.

## Ship

Run each step with `ssh -o BatchMode=yes`. `$EXCL` is one `--exclude` per entry.

1. **Sync** (gate `sync`):
   ```bash
   rsync -az [--delete] $EXCL <source> "<host>:<dest>/"
   ```
   A failure here is a failed Ship. Nothing has restarted yet, so say that the
   host now has a partial sync and the old containers are still running it.
2. **Remote setup:** `ssh <host> bash -s -- <dest> < <remote_setup>`. Non-zero
   → failed Ship, before any restart.
3. **Copies:** for each, `rsync -a --inplace <from> "<host>:<to resolved against dest>"`.
   `--inplace` keeps the inode, which a single-file bind mount needs (Notes).
4. **Pull:** `ssh <host> docker pull -q <image>` for each image. A failure is
   a WARNING line: the container keeps its current image either way.
5. **Restart** (gate `restart`, asked once before the first container), in
   `containers` order. For each container:
   - Run its `busy_check`. Busy and `busy_policy: skip` → WARNING
     "`<name>` busy, NOT restarted: the synced code isn't live in it yet" and
     go on to the next one.
   - Record the host's epoch (`ssh <host> date +%s`), then
     `ssh <host> docker restart <name>`.
   - Restart failed → WARNING with the error. `restart_failure: continue` →
     go on to the next container (the run still ends FAILED).
     `stop` → skip the rest and fail.
   - `presence: optional` and the container doesn't exist → NOTE and go on.
   - If it has a `ready_check`, poll it (every 5 s, up to `ready_timeout`)
     before restarting the next container. A timeout is a WARNING, not a stop.
6. **Stale images:** for each container that uses an `images` entry (its
   `.Config.Image` equals the entry), compare
   `.Image` with the pulled image's id. Different → WARNING: it needs a recreate.

## Verify

For every container that was restarted:

- `State.Status` is `running` and `State.StartedAt` is after its restart epoch.
- If it has a healthcheck (`.State.Health` non-null): wait for `healthy`,
  up to `watch_timeout`. `unhealthy` → failed.
- Not restart-looping: `RestartCount` is the same when checked twice, 20 s apart.
- Its `ready_check` passed in Ship.

Then:

- `health_url`, if set: 2xx, retried every 10 s up to `watch_timeout`.
- Put the last 5 log lines of each container (`docker logs --tail 5 <name>`)
  in the run output. On failure, put the last 50 in the changelog.
- **Status:** any failed restart or Verify check → **FAILED**. Otherwise, a
  container skipped as busy, a `ready_check` timeout or a stale image →
  **shipped (pending: …)** naming each, with the WARNING lines verbatim in
  Pipeline notes. They mean part of the release isn't live yet. Everything
  clean → **shipped**.

## Rollback

Gate `rollback`, always confirm.

1. **Revert forward** (preferred): `git revert` the bad commits, then a
   normal `/deploy`.
2. **Re-sync an older tag:** `git worktree add <tmp> <previous builds/docker-host/<channel>/* tag>`,
   run Ship steps 1–6 with `<tmp>/<source>` as the source, then
   `git worktree remove <tmp>`. The next normal deploy ships `HEAD` again.
   Images aren't rolled back: a pulled floating tag stays pulled.

Record the rollback in a changelog entry. The bad deploy's tag stays.

## Notes / landmines

- **`docker restart` keeps the image a container was created from.** A new
  image (pulled here or built by CI) only takes effect when the container is
  *recreated*: a Portainer stack update with "Re-pull image", or
  `docker compose up -d` wherever the compose file lives. This target never
  recreates. It warns (Ship 6) and the release is pending until someone does.
- **Why `restart_failure: continue`:** the sync already put the new code on
  disk. A container that isn't restarted keeps running the old code over the
  new files, so one container failing to start mustn't leave the others stale.
  The run still ends FAILED.
- **Single-file bind mounts:** rsync normally writes a temp file and renames
  it over the target, which gives it a new inode. A container that mounts that
  one file keeps reading the old inode. `copies` uses `--inplace`. A
  single-file mount *inside* `dest` gets the same problem from the main sync,
  so mount its directory instead.
- **Missing bind sources:** Docker creates a missing bind source as a
  root-owned **directory**, even when a file was meant. Create them in
  `remote_setup` before the first start.
- **`--delete` and runtime state:** anything the app writes under `dest` that
  isn't excluded is deleted on the next sync. Preflight 3's dry run is there to
  catch it.
- **The working tree ships, not the commit:** rsync copies untracked files too
  unless excluded. A clean tree is what keeps the tag honest.
- `ssh <host> bash -s` is a non-login shell: if `docker` lives outside the
  default `PATH` on the host, the scripts must set it.
- Remote scripts run on the host's tools (GNU `date -d`, `sed`), not the Mac's.
- Restarts kill work in flight. Long-running workers need a `busy_check`;
  that's what `busy_policy` exists for.
