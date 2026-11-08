# plex-standup-posters: provider/Radarr folder mode

The skill failed on a real batch of 14 Radarr-managed Standup folders (named `Title (Year) {imdb-tt…}`). The agent bypassed the helper and wrote a ~150-line `apply.sh`. This change moves that `apply.sh` workflow into the helper.

## What was wrong

| Problem | Cause | Fix |
|---|---|---|
| `inventory`/`install`/`verify` stopped with "video path has no bracketed YouTube ID" | Every helper path went through `youtube_id_from_path` | New folder mode, keyed on the Plex `ratingKey` |
| Discovery missed 3 of 14 (Live From Chicago, Miami Nights, The Special Special Special!) | The rule was "folders with no `movie.nfo` or poster", but the library's legacy `com.plexapp.agents.youtube` agent ignores NFOs, so these folders had an NFO and still showed blank | `inventory provider` asks Plex for Standup items in a subfolder whose title is blank, a path, or the file/folder name (case-insensitive) |
| `&& chmod 664` failed on 3 existing NFOs, so `set -e` aborted after the write | The ssh login is uid 1026, the files are owned by 911, and an ACL grants write. `chmod` fails even though writes succeed | All `chmod` removed. The old YouTube install's `; chmod … \|\| true` also hid write failures; that's fixed too |
| "Blank" titles were really the full folder path | Assumed blank; the snapshot showed `/volume1/Media/Standup/…` as the title | `filename_like` also flags titles starting with `/` |

## Helper changes (`scripts/plex-standup-posters.sh`)

- `inventory [all|youtube|provider]` (default `all`) prints TSV rows: `youtube<TAB>path` or `provider<TAB>ratingKey<TAB>folder<TAB>title`.
- `install POSTER RATING_KEY METADATA_JSON`:
  - checks the item is in the Standup section and in a one-level subfolder, and that the JSON's `imdb` matches the folder's `{imdb-tt…}`;
  - renders an XML-escaped `movie.nfo`, keeping any NFO it overwrites as `<json>.movie.nfo.orig`;
  - writes `poster.jpg` only if the folder has none;
  - sets and locks title, summary, date, year, studio, genres, directors and actor in Plex, uploads the poster, and locks the thumb.
- `verify RATING_KEY METADATA_JSON` checks:
  - `poster.jpg` exists and `movie.nfo` is byte-identical to the JSON's rendering;
  - Plex title, date, studio, genres and actor match;
  - title, summary and thumb are locked;
  - the selected upload is served at 1000x1500.
- The YouTube modes (`install POSTER VIDEO`, `verify VIDEO`) behave as before.
- All read-only ssh calls go through `ssh -n`, so a `while read` loop around the helper no longer has its stdin swallowed.

## Testing (read-only; nothing written to Plex or synfeld)

- `bash -n` and `shellcheck` are clean.
- Against the pre-fix Plex snapshot from the original session, `inventory provider` selects exactly the 14 original targets.
- The NFO renderer gives output byte-identical to all 14 NFOs `apply.sh` wrote.
- Live `inventory` returns 0 rows (everything was fixed in that session).
- Live folder-mode `verify` passes for all 14, and YouTube `verify` passes for 319847.
- Negative cases fail as intended: IMDb mismatch, missing date, wrong title (NFO mismatch), and synthetic Plex field drift.
- The live write path (`install` in folder mode) has not been run.
