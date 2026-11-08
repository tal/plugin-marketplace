---
name: plex-standup-posters
description: Use when the user asks to process new YouTube or provider-managed (Radarr) stand-up/comedy-special downloads, fix unmatched or blank-titled specials or wide thumbnails in the Plex Standup library, add folder metadata, find portrait posters, create missing comedy-special posters, add poster sidecars, or install and verify stand-up artwork in Plex. Handles the personal synfeld Standup-library workflow from discovery through sourced-or-generated 2:3 artwork and direct Plex selection.
---

# Plex Stand-up Posters

Process newly downloaded YouTube or provider-managed stand-up specials without changing videos, filenames, library agents, or unrelated media.

## Defaults

- Media host: `synfeld`
- Media directory: `/volume1/Media/Standup`
- Plex library title: `Standup`
- Credentials file: `/Users/tal/Projects/darr-manager/.env`
- Required poster output: JPEG, exactly `1000x1500`
- Helper: `${CLAUDE_PLUGIN_ROOT}/skills/plex-standup-posters/scripts/plex-standup-posters.sh`

The helper accepts overrides through `PLEX_MEDIA_HOST`, `PLEX_MEDIA_ROOT`, `PLEX_LIBRARY_TITLE`, `PLEX_SECTION_KEY`, and `PLEX_ENV_FILE`. Never print `PLEX_TOKEN` or place it in a URL; send it only in the `X-Plex-Token` header.

## Workflow

### 1. Discover what needs work

Run (if folders were just added, run `scan` first and wait for it to finish):

```bash
${CLAUDE_PLUGIN_ROOT}/skills/plex-standup-posters/scripts/plex-standup-posters.sh inventory   # all | youtube | provider
```

It prints tab-separated rows of two kinds:

- `youtube<TAB>path`: a top-level video with a YouTube-style `[video_id]` and no same-basename `.jpg` sidecar.
- `provider<TAB>ratingKey<TAB>folder<TAB>current title`: a Plex item in a subfolder (Radarr-managed, named like `Title (Year) {imdb-tt…}`) whose Plex title is blank or still the file/folder name. **It comes up whether or not a `movie.nfo` exists**, because the legacy `com.plexapp.agents.youtube` agent ignores NFOs, so a folder can have an NFO and poster on disk and still show blank in Plex.

Treat these rows as the scope unless the user names more items. Before any writes, report the count. Preserve filenames exactly, including punctuation, Unicode, and format suffixes such as `.f625`.

### 2. Resolve the real comedian and special title

For YouTube files, use the bracketed video ID with YouTube oEmbed or the official video page. For provider folders, use the folder's IMDb ID to find the TMDB record. Do not infer the comedian solely from a downloader's filename: a title token can be a special name, as with `Terapy`, rather than the performer.

Record at least: YouTube ID or Plex `ratingKey`, exact video path or folder, comedian, special title, and local poster path.

If the title or performer is ambiguous, investigate before creating art. Do not guess.

### Provider-managed folder metadata

Keep the existing folder and video names: Radarr owns these folders (Plex `/volume1/Media/Standup` is Radarr's `/media/Standup`). Radarr's Kodi NFO writer is disabled, so the helper's `movie.nfo` is the only one. For each folder, write one metadata JSON file:

```json
{
  "title": "Maria Bamford: Local Act",
  "plot": "…",
  "premiered": "2023-12-12",
  "studio": "Comedy Dynamics",
  "performer": "Maria Bamford",
  "directors": ["Bri LeRose"],
  "tmdb": 1234567
}
```

`title`, `plot`, `premiered`, `studio` and `performer` are required. `imdb` is read from the folder's `{imdb-tt…}`; if you also give it, the two must match. `tags` defaults to `[studio]`. Use the original release platform as the studio. Fix wrong TMDB summaries; don't copy them blindly.

`install RATING_KEY` (step 6) turns that JSON into an XML-escaped `movie.nfo`, saving any NFO it overwrites to `<json>.movie.nfo.orig`. It also sets and **locks** the same title, summary, date, year, studio, genres (`Comedy`, `Stand-Up Comedy`), director(s) and actor in Plex, uploads and locks the poster, and adds `poster.jpg` only if the folder has none.

### Add the performer to Plex's cast

Every special should list the person performing it as an actor, with the role left blank (or `Self` in the NFO). Provider-folder `install` does this already. For YouTube files, after resolving the Plex `ratingKey`, run:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/plex-standup-posters/scripts/plex-standup-posters.sh actor \
  RATING_KEY \
  'Performer Name'
```

The helper uses Plex's `actor[0].tag.tag` field and verifies the name appears in the item's `Role` collection. Do not refresh metadata afterward, because the legacy YouTube agent can erase manually added cast data.

This creates a text cast tag only. It does **not** create a Plex Discover person association (`tagKey`), so it will not necessarily open a performer's filmography. Plex's normal metadata API does not expose a supported cast-linking operation for these legacy-agent items. Do not claim that a person is linked unless the returned `Role` contains a canonical `tagKey` and `thumb`.

If canonical filmography links are required, stop and present the tradeoff before proceeding: migrate the library/items to a Plex metadata provider that supplies canonical cast (which may replace custom metadata), or perform a separately backed-up, Plex-stopped database migration. Never silently change the library agent or edit the live database.

### 3. Source portrait art before generating it

Search current sources in this order:

1. TMDB movie search and poster records
2. The comedian's or distributor's official page
3. Reputable streaming or retail listings
4. General image search

Accept a source only after visually inspecting the actual image. It must:

- be portrait and close enough to 2:3 to crop safely;
- visibly include both the comedian's name and special title;
- be legible at Plex-card size;
- correspond to the exact special, not merely the performer.

Prefer the highest-resolution official image. A landscape YouTube thumbnail is a reference, not a finished Plex poster.

### 4. Generate only the posters that remain missing

Use the available image-generation skill/tool in image-edit mode with the official YouTube thumbnail as the reference. Inspect the reference first. Create one poster per call so each result has an independent prompt and output.

Require:

- a native vertical 2:3 composition, not blurred bars or a naive crop;
- the performer's recognizable likeness and the reference's visual identity;
- exact, prominent comedian and special-title text;
- no YouTube marks, play buttons, watermarks, dates, invented credits, or extra copy.

Copy generated assets into the active workspace and retain their official reference images. Report which posters were sourced and which were generated.

### 5. Normalize and inspect the complete batch

Convert every final poster to a stripped, high-quality `1000x1500` JPEG. A typical ImageMagick command is:

```bash
magick input.jpg -resize '1000x1500^' -gravity center -extent 1000x1500 -strip -quality 92 output.jpg
```

Do not run this blindly when the crop would remove a face, title, border, or meaningful design element. Recompose or extend the source instead. Build a labeled contact sheet and visually inspect the entire batch for spelling, legibility, cropping, duplication, and correct title-to-file mapping.

### 6. Scan once, then install each approved poster

The user's request to “do the same” authorizes poster sidecars, poster selection and (for provider folders) `movie.nfo` and locked Plex metadata for the scoped Standup items. It does not authorize renaming videos, changing metadata agents, altering other Plex libraries, or touching media outside the inventory.

Scan only the Standup section:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/plex-standup-posters/scripts/plex-standup-posters.sh scan
```

Then install each item. Install one item first as a canary and check it, then do the rest:

```bash
H=${CLAUDE_PLUGIN_ROOT}/skills/plex-standup-posters/scripts/plex-standup-posters.sh
# YouTube file: exact remote video path
$H install /absolute/local/poster.jpg '/volume1/Media/Standup/exact video name [youtube_id].webm'
# Provider/Radarr folder: Plex ratingKey + metadata JSON (no YouTube ID needed)
$H install /absolute/local/poster.jpg 320830 /absolute/local/320830.json
```

In both modes the helper validates the poster, uploads it to `/library/metadata/{ratingKey}/posters`, and confirms that an `upload://posters/...` asset is selected. YouTube mode writes the exact same-basename `.jpg` beside the video and finds the item by YouTube ID in `Media.Part.file`. Folder mode checks that the item is in the Standup section and lives in a single subfolder, then does the NFO and metadata work described above.

Direct upload is intentional: the legacy agent may discover a local sidecar without selecting it. Keep the sidecar for portability and use the upload for reliable current display.

Never `chmod` on synfeld. The ssh login is uid 1026, but Standup files are owned by 911 and an ACL makes them writable, so `chmod` fails even though writes succeed. New files inherit the folder ACL.

### 7. Verify the result Plex actually serves

Run for every installed item:

```bash
$H verify '/volume1/Media/Standup/exact video name [youtube_id].webm'
$H verify 320830 /absolute/local/320830.json
```

Verification must establish:

- the remote sidecar exists (same-basename `.jpg`, or `poster.jpg` in a folder);
- Plex's selected poster key begins with `upload://posters/`;
- the selected image downloaded from Plex is exactly `1000x1500`;
- for folders, also: `movie.nfo` is byte-identical to the JSON's rendering; Plex's title, date, studio, genres and actor match; and title, summary and thumb are locked.

For a batch, also inspect a contact sheet built from the images downloaded back from Plex. Finish with the processed count, sourced/generated split, sidecar count, Plex verification count, and workspace path containing the final art.

## Failure boundaries

- Stop before installing any mapping that lacks a unique video path or Plex rating key, or an exact title; a YouTube ID is required only for YouTube-style files.
- Use the helper's `install`/`verify` modes rather than a hand-written script. If a mode doesn't fit, fix the helper.
- If the Standup library cannot be resolved uniquely, do not scan another section.
- If an upload fails, leave already installed items intact, report the exact failed item, and resume from it after correction.
- If an actor update fails, leave the poster and metadata intact, report the affected rating key, and retry only that cast update.
- Never expose credentials in logs, skill output, generated files, or URLs.
- Do not delete source images, generated originals, videos, or existing artwork.
