#!/usr/bin/env bash
set -euo pipefail

media_host=${PLEX_MEDIA_HOST:-synfeld}
media_root=${PLEX_MEDIA_ROOT:-/volume1/Media/Standup}
library_title=${PLEX_LIBRARY_TITLE:-Standup}
env_file=${PLEX_ENV_FILE:-/Users/tal/Projects/darr-manager/.env}

usage() {
  printf '%s\n' \
    'Usage:' \
    '  plex-standup-posters.sh inventory [all|youtube|provider]' \
    '  plex-standup-posters.sh scan' \
    '  plex-standup-posters.sh install LOCAL_POSTER REMOTE_VIDEO' \
    '  plex-standup-posters.sh install LOCAL_POSTER RATING_KEY METADATA_JSON' \
    '  plex-standup-posters.sh verify REMOTE_VIDEO' \
    '  plex-standup-posters.sh verify RATING_KEY METADATA_JSON' \
    '  plex-standup-posters.sh actor RATING_KEY ACTOR_NAME' \
    '' \
    'REMOTE_VIDEO is a top-level YouTube file with a bracketed [video_id].' \
    'RATING_KEY is the Plex item of a provider/Radarr folder.'
}

die() {
  printf 'plex-standup-posters: %s\n' "$*" >&2
  exit 1
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

remote_quote() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

# Runs a command on the media host. Paths must already be remote_quote'd.
# -n keeps ssh from swallowing the caller's stdin (e.g. a `while read` loop).
remote() {
  # shellcheck disable=SC2029
  ssh -n "$media_host" "$1"
}

tmp_dir=
make_tmp_dir() {
  tmp_dir=$(mktemp -d -t plex-standup-posters-XXXXXX)
  trap 'rm -rf "$tmp_dir"' EXIT
}

load_plex_env() {
  [[ -f "$env_file" ]] || die "credentials file not found: $env_file"
  set -a
  # shellcheck disable=SC1090
  source "$env_file"
  set +a
  [[ -n "${PLEX_URL:-}" && -n "${PLEX_TOKEN:-}" ]] \
    || die 'PLEX_URL and PLEX_TOKEN must be defined in the credentials file'
}

plex_json() {
  curl -fsS \
    -H 'Accept: application/json' \
    -H "X-Plex-Token: $PLEX_TOKEN" \
    "$PLEX_URL$1"
}

# Every Plex PUT goes through here so the token stays in a header.
plex_put() {
  local rating_key=$1
  shift
  curl -fsS -X PUT -G \
    -H "X-Plex-Token: $PLEX_TOKEN" \
    "$@" \
    "$PLEX_URL/library/metadata/$rating_key" >/dev/null
}

resolve_section_key() {
  if [[ -n "${PLEX_SECTION_KEY:-}" ]]; then
    printf '%s\n' "$PLEX_SECTION_KEY"
    return
  fi

  local matches
  matches=$(plex_json '/library/sections' \
    | jq -r --arg title "$library_title" \
      '.MediaContainer.Directory[] | select(.title == $title) | .key')
  [[ $(printf '%s\n' "$matches" | sed '/^$/d' | wc -l | tr -d ' ') == 1 ]] \
    || die "could not uniquely resolve Plex library: $library_title"
  printf '%s\n' "$matches"
}

# True when a Plex title is blank or is just the file/folder name or path, which is
# what the legacy com.plexapp.agents.youtube agent leaves on folders it can't
# match. It ignores movie.nfo, so an NFO on disk does not mean Plex has data.
# shellcheck disable=SC2016 # jq program, not shell expansion
jq_filename_like='
  def norm: ascii_downcase | gsub("\\s+"; " ") | ltrimstr(" ") | rtrimstr(" ");
  def filename_like($file):
    ($file | split("/")) as $parts
    | ($parts[-1]) as $base
    | ($parts[-2] // "") as $folder
    | ((. // "") | norm) as $t
    | $t == ""
      or ($t | startswith("/"))
      or $t == ($base | norm)
      or $t == ($base | sub("\\.[^.]+$"; "") | norm)
      or $t == ($folder | norm)
      or $t == ($folder | gsub("\\{[^}]*\\}|\\([0-9]{4}\\)"; "") | norm)
      or ($t | test("\\{(imdb|tmdb|tvdb)-|\\.(mkv|mp4|m4v|webm|avi)$"));
'

youtube_id_from_path() {
  local path=$1
  local id
  id=$(printf '%s\n' "$path" | sed -nE 's/.*\[([A-Za-z0-9_-]{11})\].*/\1/p')
  [[ -n "$id" ]] \
    || die "video path has no bracketed YouTube ID (use RATING_KEY mode for provider folders): $path"
  printf '%s\n' "$id"
}

validate_remote_video() {
  local video=$1
  local quoted_video
  [[ "$video" == "$media_root/"* ]] \
    || die "video is outside configured media root: $video"
  quoted_video=$(remote_quote "$video")
  remote "test -f $quoted_video" \
    || die "remote video does not exist: $video"
}

rating_key_for_video() {
  local section=$1
  local id=$2
  local keys
  keys=$(plex_json "/library/sections/$section/all" \
    | jq -r --arg needle "[$id]" '
        .MediaContainer.Metadata[]
        | select(any(.Media[]?.Part[]?; (.file // "") | contains($needle)))
        | .ratingKey
      ')
  [[ $(printf '%s\n' "$keys" | sed '/^$/d' | wc -l | tr -d ' ') == 1 ]] \
    || die "could not uniquely resolve Plex item for YouTube ID: $id"
  printf '%s\n' "$keys"
}

# Prints the provider folder for a ratingKey after checking that the item is
# in the Standup section and lives in a subfolder of the media root.
folder_for_rating_key() {
  local section=$1
  local rating_key=$2
  local item item_section file folder quoted_folder
  [[ "$rating_key" =~ ^[0-9]+$ ]] || die "RATING_KEY must be numeric: $rating_key"
  item=$(plex_json "/library/metadata/$rating_key")
  item_section=$(jq -r '.MediaContainer.Metadata[0].librarySectionID // empty | tostring' <<< "$item")
  [[ "$item_section" == "$section" ]] \
    || die "ratingKey=$rating_key is not in the $library_title section"
  file=$(jq -r '.MediaContainer.Metadata[0].Media[0].Part[0].file // empty' <<< "$item")
  folder=${file%/*}
  [[ -n "$file" && "$folder" == "$media_root/"* && "$folder" != "$media_root/"*/* ]] \
    || die "ratingKey=$rating_key is not a one-level provider folder under $media_root: $file"
  quoted_folder=$(remote_quote "$folder")
  remote "test -d $quoted_folder" \
    || die "remote folder does not exist: $folder"
  printf '%s\n' "$folder"
}

validate_metadata() {
  local metadata=$1
  [[ -f "$metadata" ]] || die "metadata JSON not found: $metadata"
  jq -e '
    def text: type == "string" and length > 0;
    (.title | text)
    and (.plot | text)
    and (.premiered | type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$"))
    and (.studio | text)
    and (.performer | text)
    and ((.directors // []) | type == "array" and all(text))
    and ((.tags // []) | type == "array" and all(text))
    and ((.imdb // "") | type == "string" and test("^(tt[0-9]+)?$"))
    and ((.tmdb // 0) | tostring | test("^[0-9]+$"))
  ' "$metadata" >/dev/null \
    || die "metadata JSON needs title, plot, premiered (YYYY-MM-DD), studio, performer; optional directors[], tags[], tmdb, imdb (tt…): $metadata"
}

# IMDb ID from the metadata, cross-checked against the folder's {imdb-tt…}.
imdb_for_folder() {
  local metadata=$1
  local folder=$2
  local from_json from_folder
  from_json=$(jq -r '.imdb // empty' "$metadata")
  from_folder=$(printf '%s\n' "${folder##*/}" | sed -nE 's/.*\{imdb-(tt[0-9]+)\}.*/\1/p')
  if [[ -n "$from_json" && -n "$from_folder" && "$from_json" != "$from_folder" ]]; then
    die "metadata imdb=$from_json does not match folder imdb=$from_folder: $folder"
  fi
  printf '%s\n' "${from_json:-$from_folder}"
}

render_nfo() {
  local metadata=$1
  local imdb=$2
  jq -r --arg imdb "$imdb" '
    def x: tostring | @html;
    . as $m
    | [
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\" ?>",
        "<movie>",
        "  <title>\($m.title | x)</title>",
        "  <originaltitle>\($m.title | x)</originaltitle>",
        "  <plot>\($m.plot | x)</plot>",
        "  <year>\($m.premiered[0:4])</year>",
        "  <premiered>\($m.premiered)</premiered>",
        "  <studio>\($m.studio | x)</studio>",
        "  <genre>Comedy</genre>",
        "  <genre>Stand-Up Comedy</genre>",
        (($m.tags // [$m.studio])[] | "  <tag>\(x)</tag>"),
        (if $m.tmdb then "  <uniqueid type=\"tmdb\" default=\"true\">\($m.tmdb | x)</uniqueid>" else empty end),
        (if $imdb != "" then "  <uniqueid type=\"imdb\"\(if $m.tmdb then "" else " default=\"true\"" end)>\($imdb)</uniqueid>" else empty end),
        (($m.directors // [])[] | "  <director>\(x)</director>"),
        "  <actor>",
        "    <name>\($m.performer | x)</name>",
        "    <role>Self</role>",
        "    <order>0</order>",
        "  </actor>",
        "</movie>"
      ]
    | join("\n")
  ' "$metadata"
}

check_poster_file() {
  local poster=$1
  [[ -f "$poster" ]] || die "local poster not found: $poster"
  [[ $(magick identify -format '%wx%h' "$poster") == 1000x1500 ]] \
    || die "poster must be exactly 1000x1500: $poster"
}

# Writes stdin to a remote file. No chmod: Standup files are owned by 911 and
# made writable to the ssh user by an ACL, so chmod fails although the write
# succeeds, and new files inherit the folder ACL anyway.
remote_write() {
  local quoted
  quoted=$(remote_quote "$1")
  # shellcheck disable=SC2029
  base64 | ssh "$media_host" "base64 -d > $quoted"
}

upload_poster() {
  local rating_key=$1
  local poster=$2
  local status selected
  status=$(curl -sS -o /dev/null -w '%{http_code}' \
    -X POST \
    -H 'Content-Type: image/jpeg' \
    -H "X-Plex-Token: $PLEX_TOKEN" \
    --data-binary "@$poster" \
    "$PLEX_URL/library/metadata/$rating_key/posters")
  [[ "$status" == 200 ]] \
    || die "Plex poster upload failed for ratingKey=$rating_key HTTP=$status"

  selected=$(plex_json "/library/metadata/$rating_key/posters" \
    | jq -r '.MediaContainer.Metadata[] | select(.selected == true) | .ratingKey')
  [[ "$selected" == upload://posters/* ]] \
    || die "uploaded poster is not selected for ratingKey=$rating_key"
}

# Prints the dimensions of the selected poster Plex serves, which must be an
# uploaded 1000x1500 asset.
verify_selected_poster() {
  local rating_key=$1
  local posters selected thumb downloaded dimensions
  posters=$(plex_json "/library/metadata/$rating_key/posters")
  selected=$(jq -r \
    '.MediaContainer.Metadata[] | select(.selected == true) | .ratingKey' \
    <<< "$posters")
  thumb=$(jq -r \
    '.MediaContainer.Metadata[] | select(.selected == true) | .thumb' \
    <<< "$posters")
  [[ "$selected" == upload://posters/* ]] \
    || die "selected Plex poster is not an uploaded asset for ratingKey=$rating_key: $selected"

  downloaded="$tmp_dir/served-$rating_key.jpg"
  curl -fsS \
    -H "X-Plex-Token: $PLEX_TOKEN" \
    "$PLEX_URL$thumb" \
    -o "$downloaded"
  dimensions=$(magick identify -format '%wx%h' "$downloaded")
  [[ "$dimensions" == 1000x1500 ]] \
    || die "selected Plex poster for ratingKey=$rating_key has unexpected dimensions: $dimensions"
  printf '%s\n' "$dimensions"
}

is_rating_key() {
  [[ "$1" =~ ^[0-9]+$ ]]
}

inventory_youtube() {
  local quoted_root
  quoted_root=$(remote_quote "$media_root")
  remote "find $quoted_root -maxdepth 1 -type f" \
    | awk '
        BEGIN { IGNORECASE = 1 }
        /\[[A-Za-z0-9_-]{11}\].*\.(mp4|m4v|mkv|webm)$/ {
          videos[++count] = $0
          stem = $0
          sub(/\.[^.]+$/, "", stem)
          expected[count] = stem ".jpg"
          next
        }
        /\.jpg$/ { posters[$0] = 1 }
        END {
          for (i = 1; i <= count; i++) {
            if (!posters[expected[i]]) print "youtube\t" videos[i]
          }
        }
      '
}

inventory_provider() {
  local section
  section=$(resolve_section_key)
  plex_json "/library/sections/$section/all" \
    | jq -r --arg root "$media_root" "$jq_filename_like"'
        .MediaContainer.Metadata[]
        | (.Media[0].Part[0].file // "") as $file
        | ($file | split("/") | .[:-1] | join("/")) as $folder
        | select($folder | startswith($root + "/"))
        | select(.title | filename_like($file))
        | ["provider", .ratingKey, $folder, (.title // "")]
        | @tsv
      '
}

inventory() {
  local mode=${1:-all}
  case $mode in
    all|youtube|provider) ;;
    *) usage >&2; exit 2 ;;
  esac
  if [[ "$mode" != provider ]]; then
    require_command ssh
    inventory_youtube
  fi
  if [[ "$mode" != youtube ]]; then
    require_command curl
    require_command jq
    load_plex_env
    inventory_provider
  fi
}

scan() {
  require_command curl
  require_command jq
  load_plex_env
  local section
  section=$(resolve_section_key)
  curl -fsS \
    -H "X-Plex-Token: $PLEX_TOKEN" \
    "$PLEX_URL/library/sections/$section/refresh" >/dev/null
  printf 'scan-started\tsection=%s\tlibrary=%s\n' "$section" "$library_title"
}

install_youtube() {
  local poster=$1
  local video=$2
  check_poster_file "$poster"
  validate_remote_video "$video"
  load_plex_env

  local id section rating_key sidecar
  id=$(youtube_id_from_path "$video")
  section=$(resolve_section_key)
  rating_key=$(rating_key_for_video "$section" "$id")
  sidecar=${video%.*}.jpg

  remote_write "$sidecar" < "$poster"
  upload_poster "$rating_key" "$poster"

  printf 'installed\tyoutube=%s\tratingKey=%s\tsidecar=%s\n' \
    "$id" "$rating_key" "$sidecar"
}

install_folder() {
  local poster=$1
  local rating_key=$2
  local metadata=$3
  check_poster_file "$poster"
  validate_metadata "$metadata"
  load_plex_env
  make_tmp_dir

  local section folder imdb nfo backup quoted_nfo quoted_poster poster_sidecar
  section=$(resolve_section_key)
  folder=$(folder_for_rating_key "$section" "$rating_key")
  imdb=$(imdb_for_folder "$metadata" "$folder")
  nfo="$tmp_dir/movie.nfo"
  render_nfo "$metadata" "$imdb" > "$nfo"
  quoted_nfo=$(remote_quote "$folder/movie.nfo")
  quoted_poster=$(remote_quote "$folder/poster.jpg")

  # Keep a local copy of any NFO this overwrites, beside the metadata JSON.
  backup="${metadata%.json}.movie.nfo.orig"
  if [[ ! -e "$backup" ]] && remote "test -f $quoted_nfo"; then
    remote "cat $quoted_nfo" > "$backup"
  fi
  remote_write "$folder/movie.nfo" < "$nfo"

  # An existing poster.jpg is existing artwork: keep it.
  if remote "test -e $quoted_poster"; then
    poster_sidecar=kept
  else
    remote_write "$folder/poster.jpg" < "$poster"
    poster_sidecar=new
  fi

  # The legacy agent ignores movie.nfo, so set and lock the same fields in Plex.
  local -a args=(
    --data-urlencode type=1
    --data-urlencode "id=$rating_key"
    --data-urlencode "title.value=$(jq -r .title "$metadata")"
    --data-urlencode title.locked=1
    --data-urlencode "summary.value=$(jq -r .plot "$metadata")"
    --data-urlencode summary.locked=1
    --data-urlencode "originallyAvailableAt.value=$(jq -r .premiered "$metadata")"
    --data-urlencode originallyAvailableAt.locked=1
    --data-urlencode "year.value=$(jq -r '.premiered[0:4]' "$metadata")"
    --data-urlencode year.locked=1
    --data-urlencode "studio.value=$(jq -r .studio "$metadata")"
    --data-urlencode studio.locked=1
    --data-urlencode 'genre[0].tag.tag=Comedy'
    --data-urlencode 'genre[1].tag.tag=Stand-Up Comedy'
    --data-urlencode genre.locked=1
    --data-urlencode "actor[0].tag.tag=$(jq -r .performer "$metadata")"
    --data-urlencode 'actor[0].order=0'
    --data-urlencode actor.locked=1
    --data-urlencode director.locked=1
  )
  local i=0 director
  while IFS= read -r director; do
    args+=(--data-urlencode "director[$i].tag.tag=$director")
    i=$((i + 1))
  done < <(jq -r '(.directors // [])[]' "$metadata")
  plex_put "$rating_key" "${args[@]}"

  upload_poster "$rating_key" "$poster"
  plex_put "$rating_key" \
    --data-urlencode type=1 \
    --data-urlencode "id=$rating_key" \
    --data-urlencode thumb.locked=1

  printf 'installed\tratingKey=%s\tfolder=%s\tnfo=written\tposter_sidecar=%s\n' \
    "$rating_key" "$folder" "$poster_sidecar"
}

install() {
  require_command base64
  require_command curl
  require_command jq
  require_command magick
  require_command ssh
  if [[ $# == 2 ]] && ! is_rating_key "$2"; then
    install_youtube "$@"
  elif [[ $# == 3 ]] && is_rating_key "$2"; then
    install_folder "$@"
  else
    usage >&2
    exit 2
  fi
}

verify_youtube() {
  local video=$1
  validate_remote_video "$video"
  load_plex_env
  make_tmp_dir

  local id section rating_key sidecar quoted_sidecar dimensions
  id=$(youtube_id_from_path "$video")
  section=$(resolve_section_key)
  rating_key=$(rating_key_for_video "$section" "$id")
  sidecar=${video%.*}.jpg
  quoted_sidecar=$(remote_quote "$sidecar")
  remote "test -s $quoted_sidecar" \
    || die "sidecar does not exist or is empty: $sidecar"

  dimensions=$(verify_selected_poster "$rating_key")
  printf 'verified\tyoutube=%s\tratingKey=%s\tdimensions=%s\n' \
    "$id" "$rating_key" "$dimensions"
}

verify_folder() {
  local rating_key=$1
  local metadata=$2
  validate_metadata "$metadata"
  load_plex_env
  make_tmp_dir

  local section folder imdb quoted_folder problems dimensions
  section=$(resolve_section_key)
  folder=$(folder_for_rating_key "$section" "$rating_key")
  imdb=$(imdb_for_folder "$metadata" "$folder")
  quoted_folder=$(remote_quote "$folder")

  remote "test -s $quoted_folder/poster.jpg" \
    || die "poster.jpg does not exist or is empty in: $folder"
  render_nfo "$metadata" "$imdb" > "$tmp_dir/expected.nfo"
  remote "cat $quoted_folder/movie.nfo" > "$tmp_dir/remote.nfo" \
    || die "movie.nfo is missing in: $folder"
  cmp -s "$tmp_dir/expected.nfo" "$tmp_dir/remote.nfo" \
    || die "movie.nfo does not match the metadata JSON in: $folder"

  problems=$(plex_json "/library/metadata/$rating_key" \
    | jq -r --slurpfile m "$metadata" '
        .MediaContainer.Metadata[0] as $p
        | $m[0] as $m
        | [.MediaContainer.Metadata[0].Field[]? | select(.locked) | .name] as $locked
        | [
            (if $p.title != $m.title then "title" else empty end),
            (if $p.originallyAvailableAt != $m.premiered then "originallyAvailableAt" else empty end),
            (if $p.studio != $m.studio then "studio" else empty end),
            (if ([$p.Role[]?.tag] | index($m.performer)) == null then "actor" else empty end),
            (if (["Comedy", "Stand-Up Comedy"] - [$p.Genre[]?.tag]) != [] then "genre" else empty end),
            (["title", "summary", "thumb"] - $locked | .[] | "\(.)-unlocked")
          ]
        | join(",")
      ')
  [[ -z "$problems" ]] \
    || die "Plex metadata for ratingKey=$rating_key does not match: $problems"

  dimensions=$(verify_selected_poster "$rating_key")
  printf 'verified\tratingKey=%s\tfolder=%s\tdimensions=%s\n' \
    "$rating_key" "$folder" "$dimensions"
}

verify() {
  require_command curl
  require_command jq
  require_command magick
  require_command ssh
  if [[ $# == 1 ]] && ! is_rating_key "$1"; then
    verify_youtube "$@"
  elif [[ $# == 2 ]] && is_rating_key "$1"; then
    verify_folder "$@"
  else
    usage >&2
    exit 2
  fi
}

actor() {
  [[ $# == 2 ]] || { usage >&2; exit 2; }
  require_command curl
  local rating_key=$1
  local actor_name=$2
  load_plex_env

  plex_put "$rating_key" \
    --data-urlencode "actor[0].tag.tag=$actor_name" \
    --data-urlencode 'actor[0].order=0'

  local selected
  selected=$(plex_json "/library/metadata/$rating_key" \
    | jq -r --arg actor "$actor_name" \
      '.MediaContainer.Metadata[0].Role[]? | select(.tag == $actor) | .tag' \
    | head -n 1)
  [[ "$selected" == "$actor_name" ]] \
    || die "actor was not added to ratingKey=$rating_key"
  printf 'actor-set\tratingKey=%s\tactor=%s\n' "$rating_key" "$actor_name"
}

case ${1:-} in
  inventory)
    [[ $# -le 2 ]] || { usage >&2; exit 2; }
    shift
    inventory "$@"
    ;;
  scan)
    [[ $# == 1 ]] || { usage >&2; exit 2; }
    scan
    ;;
  install)
    shift
    install "$@"
    ;;
  verify)
    shift
    verify "$@"
    ;;
  actor)
    shift
    actor "$@"
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
