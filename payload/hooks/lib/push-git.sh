#!/usr/bin/env bash
PG_UNREAD=3
PG_SAID=""

pg__said() { PG_SAID="$1"; printf 'push-git: %s\n' "$1" >&2; }

if [ -n "${PG_DIR:-}" ] && [ -f "$PG_DIR/from" ] && [ -d "$PG_DIR/git" ]; then
  pg__said "lib/push-git.sh was loaded again while a reading was open at '$PG_DIR', and loading it empties PG_DIR, so that reading is read and closed only by a caller that kept its folder in a variable of its own"
fi
PG_DIR=""

pg__git() (
  git_folder="$1"
  shift
  cd "$git_folder" 2>/dev/null || exit 128
  exec env -i PATH="$PATH" GIT_DIR="$git_folder" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
    GIT_ATTR_NOSYSTEM=1 GIT_NO_REPLACE_OBJECTS=1 git "$@"
)

pg__held() {
  local dir="${1:-}"
  case "${dir##*/}" in push-git.[0-9]*.*) [ -f "$dir/from" ] && [ -d "$dir/git" ] && return 0 ;; esac
  pg__said "no reading is open at '$dir'"
  return "$PG_UNREAD"
}

pg__is_id() {
  local dir="$1" id="$2" width=""
  IFS= read -r width < "$dir/width" || return 1
  case "$id" in ''|*[!0-9a-f]*) return 1 ;; esac
  [ "${#id}" -eq "$width" ]
}

pg__ids() {
  local dir="$1" id
  shift
  for id in "$@"; do
    pg__is_id "$dir" "$id" || { pg__said "'$id' is not a full object id"; return "$PG_UNREAD"; }
  done
}

pg__remove_folders_of_ended_readers() (
  made_in="$1"
  set +f
  shopt -u failglob
  for left in "$made_in"/push-git.*.*; do
    [ -d "$left" ] || continue
    owner="${left##*/push-git.}"
    owner="${owner%%.*}"
    case "$owner" in ''|*[!0-9]*) continue ;; esac
    case "$(LC_ALL=C; kill -0 "$owner" 2>&1)" in *"No such process"*) rm -rf "$left" 2>/dev/null ;; esac
  done
  exit 0
)

pg__fill() (
  dir="$1"
  repository="$2"
  said="$(env -i PATH="$PATH" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
    git -C "$repository" rev-parse --path-format=absolute --show-object-format --absolute-git-dir --git-path objects)" || exit 1
  format="${said%%$'\n'*}"
  paths="${said#*$'\n'}"
  from="${paths%%$'\n'*}"
  objects="${paths#*$'\n'}"
  case "$format" in sha1) width=40 ;; sha256) width=64 ;; *) exit 1 ;; esac
  case "$from" in /*) ;; *) exit 1 ;; esac
  case "$objects" in *$'\n'*) exit 1 ;; /*) ;; *) exit 1 ;; esac
  [ -d "$from" ] && [ -d "$objects" ] || exit 1
  mkdir "$dir/git" "$dir/git/objects" "$dir/git/objects/info" "$dir/git/refs" || exit 2
  printf 'ref: refs/heads/none\n' > "$dir/git/HEAD" || exit 2
  {
    if [ "$format" = sha1 ]; then printf '[core]\n\trepositoryformatversion = 0\n'
    else printf '[extensions]\n\tobjectformat = %s\n[core]\n\trepositoryformatversion = 1\n' "$format"; fi
    printf '\tbare = true\n\tcommitGraph = false\n'
  } > "$dir/git/config" || exit 2
  printf '%s\n' "$objects" > "$dir/git/objects/info/alternates" || exit 2
  printf '%s\n' "$width" > "$dir/width" || exit 2
  printf '%s\n' "$from" > "$dir/from" || exit 2
)

pg_open() {
  local repository="${1:-}" made_in="${TMPDIR:-/tmp}" owner made rc=0
  PG_DIR=""
  PG_SAID=""
  if [ -z "$repository" ]; then pg__said "no repository was named"; return "$PG_UNREAD"; fi
  made_in="$(CDPATH='' cd -- "$made_in" 2>/dev/null && pwd -P)" \
    || { pg__said "no folder could be made in ${TMPDIR:-/tmp}"; return "$PG_UNREAD"; }
  pg__remove_folders_of_ended_readers "$made_in" || :
  owner="$(exec /bin/sh -c 'printf "%s" "$PPID"')" || owner=""
  case "$owner" in ''|*[!0-9]*) pg__said "the reading shell could not be named"; return "$PG_UNREAD" ;; esac
  made="$(mktemp -d "$made_in/push-git.$owner.XXXXXX" 2>/dev/null)" && [ -d "$made" ] \
    || { pg__said "no folder could be made in $made_in"; return "$PG_UNREAD"; }
  pg__fill "$made" "$repository" || rc=$?
  if [ "$rc" -ne 0 ]; then
    rm -rf "$made"
    case "$rc" in
      2) pg__said "the folder made in $made_in could not be written" ;;
      *) pg__said "the repository at $repository could not be read" ;;
    esac
    return "$PG_UNREAD"
  fi
  PG_DIR="$made"
}

pg_close() {
  local dir="${1:-}"
  pg__held "$dir" || return "$PG_UNREAD"
  if ! rm -rf "$dir"; then pg__said "$dir could not be removed"; return "$PG_UNREAD"; fi
  if [ "$PG_DIR" = "$dir" ]; then PG_DIR=""; fi
}

pg_ask() {
  local dir="${1:-}" said="" rc=0
  pg__held "$dir" || return "$PG_UNREAD"
  shift
  { said="$(pg__git "$dir/git" "$@" 2>&1 >&3 3>&-)" || rc=$?; } 3>&1
  if [ -n "$said" ]; then printf '%s\n' "$said" >&2; fi
  case "$rc" in
    0) return 0 ;;
    1) case $'\n'"$said" in *$'\n'error:*|*$'\n'fatal:*) return "$PG_UNREAD" ;; esac; return 1 ;;
    *) return "$PG_UNREAD" ;;
  esac
}

PG_ASSET_TYPES=(ttf otf ttc woff woff2 eot png jpg jpeg gif webp ico icns bmp tif tiff avif heic psd pdf doc docx xls xlsx ppt pptx
  zip tar gz tgz bz2 xz zst 7z jar wasm sqlite sqlite3 db mp3 mp4 m4a mov wav ogg webm)

PG__ASSET_ENDINGS=()

pg__asset_endings() {
  local small=abcdefghijklmnopqrstuvwxyz capitals=ABCDEFGHIJKLMNOPQRSTUVWXYZ type rest one before ending
  PG__ASSET_ENDINGS=()
  for type in "${PG_ASSET_TYPES[@]}"; do
    ending=""
    rest="$type"
    while [ -n "$rest" ]; do
      one="${rest:0:1}"
      rest="${rest:1}"
      case "$one" in
        [abcdefghijklmnopqrstuvwxyz]) before="${small%%"$one"*}"; ending="$ending[$one${capitals:${#before}:1}]" ;;
        [0123456789]) ending="$ending$one" ;;
        *) PG__ASSET_ENDINGS=(); return 1 ;;
      esac
    done
    PG__ASSET_ENDINGS+=("$ending")
  done
  [ "${#PG__ASSET_ENDINGS[@]}" -gt 0 ]
}

pg__asset_rules() {
  local rules="* diff" ending
  pg__asset_endings || return 1
  for ending in "${PG__ASSET_ENDINGS[@]}"; do
    rules="$rules"$'\n'"*.$ending !diff"
  done
  printf '%s\n' "$rules"
}

pg_asset_file() {
  local file="${1:-}" ending nulls
  [ -f "$file" ] || return 1
  pg__asset_endings || return 1
  for ending in "${PG__ASSET_ENDINGS[@]}"; do
    case "$file" in *.$ending) ;; *) continue ;; esac
    nulls="$(LC_ALL=C head -c 8000 "$file" 2>/dev/null | LC_ALL=C tr -cd '\000' | LC_ALL=C wc -c)" || return 1
    [ "${nulls//[!0-9]/}" -gt 0 ] 2>/dev/null
    return
  done
  return 1
}

pg_diff() {
  local dir="${1:-}" from="${2:-}" to="${3:-}"
  pg__held "$dir" || return "$PG_UNREAD"
  pg__ids "$dir" "$from" "$to" || return "$PG_UNREAD"
  shift 3
  { pg__asset_rules > "$dir/assets"; } 2>/dev/null \
    || { pg__said "the list of asset types could not be written in $dir"; return "$PG_UNREAD"; }
  pg_ask "$dir" -c core.quotePath=false -c core.attributesFile="$dir/assets" diff "$from" "$to" "$@"
}

pg_without_nulls() {
  local -a ended
  "$@" | LC_ALL=C tr -d '\000'
  ended=("${PIPESTATUS[@]}")
  if [ "${ended[0]}" -ne 0 ]; then return "${ended[0]}"; fi
  if [ "${ended[1]}" -ne 0 ]; then return "$PG_UNREAD"; fi
}

pg_names() {
  local dir="${1:-}" from="${2:-}" to="${3:-}"
  pg__held "$dir" || return "$PG_UNREAD"
  pg__ids "$dir" "$from" "$to" || return "$PG_UNREAD"
  shift 3
  pg_ask "$dir" diff --no-renames --name-only -z "$from" "$to" "$@"
}

pg_name_lines() (
  set -o pipefail
  pg_names "$@" | pg_lines_from_names
)

pg_lines_from_names() (
  LC_ALL=C
  while IFS= read -r -d '' name; do
    case "$name" in
      '"'*|*[[:cntrl:]]*) name="$(pg__in_quotes "$name")" ;;
      *[!\ -~]*) printf '%s' "$name" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 || name="$(pg__in_quotes "$name")" ;;
    esac
    printf '%s\n' "$name"
  done
)

pg__in_quotes() (
  LC_ALL=C
  rest="$1"
  out=""
  while [ -n "$rest" ]; do
    one="${rest:0:1}"
    rest="${rest:1}"
    case "$one" in
      '"'|'\') out="$out\\$one" ;;
      $'\n') out="$out\\n" ;;
      $'\t') out="$out\\t" ;;
      [\ -~]) out="$out$one" ;;
      *) printf -v code '%d' "'$one"; printf -v one '\\%03o' "$((code & 255))"; out="$out$one" ;;
    esac
  done
  printf '"%s"' "$out"
)

pg_merge() {
  local dir="${1:-}" ours="${2:-}" theirs="${3:-}" said tree rc=0
  pg__held "$dir" || return "$PG_UNREAD"
  pg__ids "$dir" "$ours" "$theirs" || return "$PG_UNREAD"
  said="$(pg_ask "$dir" merge-tree --write-tree --no-messages "$ours" "$theirs")" || rc=$?
  [ "$rc" -le 1 ] || return "$PG_UNREAD"
  tree="${said%%$'\n'*}"
  pg__is_id "$dir" "$tree" || return "$PG_UNREAD"
  printf '%s\n' "$tree"
  return "$rc"
}

pg__attribute_files_are_here() {
  local dir="$1" commit="$2" files ids said missing
  files="$(pg_ask "$dir" ls-tree -r "$commit" < /dev/null)" || return "$PG_UNREAD"
  ids="$(LC_ALL=C sed -nE '/[	\/]\.gitattributes"?$/s/^[0-7]+ blob ([0-9a-f]+)	.*/\1/p' <<< "$files")" || return "$PG_UNREAD"
  [ -n "$ids" ] || return 0
  said="$(pg_ask "$dir" cat-file --batch 2>/dev/null <<< "$ids" | LC_ALL=C tr -d '\0'; exit "${PIPESTATUS[0]}")" || return "$PG_UNREAD"
  missing="$(LC_ALL=C grep -Ec '^[0-9a-f]{40,64} missing$' <<< "$said")" || :
  [ "$missing" = 0 ] || return "$PG_UNREAD"
}

pg_attributes() {
  local dir="${1:-}" commit="${2:-}"
  pg__held "$dir" || return "$PG_UNREAD"
  pg__ids "$dir" "$commit" || return "$PG_UNREAD"
  shift 2
  pg__attribute_files_are_here "$dir" "$commit" \
    || { pg__said "the attributes $commit carries could not be read"; return "$PG_UNREAD"; }
  pg_ask "$dir" check-attr --source "$commit" -z --stdin "$@"
}

pg__reference_id() (
  repository_git="$1"
  wanted="$2"
  listed="$(pg__git "$repository_git" for-each-ref --format='%(refname) %(objectname) %(symref)' "$wanted" 2>&1)" \
    || { pg__said "$listed"; exit "$PG_UNREAD"; }
  while IFS=' ' read -r name id target; do
    case "$name" in ''|refs/*) ;; *) pg__said "$listed"; exit "$PG_UNREAD" ;; esac
  done <<< "$listed" || exit "$PG_UNREAD"
  while IFS=' ' read -r name id target; do
    [ "$name" = "$wanted" ] || continue
    case "$name>$target" in
      *'>'|refs/remotes/*'>refs/remotes/'*) ;;
      refs/remotes/*) pg__said "$name leads to $target, which is not on a remote"; exit "$PG_UNREAD" ;;
    esac
    printf '%s\n' "$id"
    exit 0
  done <<< "$listed" || exit "$PG_UNREAD"
  rc=0
  pg__git "$repository_git" show-ref --verify --quiet "$wanted" || rc=$?
  case "$rc>$wanted" in
    '1>'*) exit 1 ;;
    '0>refs/heads/'*) pg__git "$repository_git" show-ref --verify --hash "$wanted" || exit "$PG_UNREAD" ;;
    *) pg__said "$wanted is not listed under that name, and could not be read"; exit "$PG_UNREAD" ;;
  esac
)

pg_commit() {
  local dir="${1:-}" name="${2:-}" from="" id target rc=0
  pg__held "$dir" || return "$PG_UNREAD"
  IFS= read -r from < "$dir/from" || return "$PG_UNREAD"
  case "$name" in
    *[[:space:][:cntrl:]~^:?*\[\\]*|*..*|*'@{'*|*//*|*/) pg__said "'$name' is not a full reference name"; return "$PG_UNREAD" ;;
    HEAD)
      target="$(pg__git "$from" symbolic-ref --quiet HEAD)" || rc=$?
      case "$rc" in
        0) id="$(pg__reference_id "$from" "$target")" || rc=$? ;;
        1) rc=0; id="$(pg__git "$from" show-ref --verify --hash HEAD)" || return "$PG_UNREAD" ;;
        *) return "$PG_UNREAD" ;;
      esac ;;
    refs/*) id="$(pg__reference_id "$from" "$name")" || rc=$? ;;
    *) pg__said "'$name' is not a full reference name"; return "$PG_UNREAD" ;;
  esac
  [ "$rc" -eq 0 ] || return "$rc"
  pg__ids "$dir" "$id" || return "$PG_UNREAD"
  id="$(pg_ask "$dir" rev-parse --verify --quiet "$id^{commit}")" \
    || { pg__said "$name names no commit that is here"; return "$PG_UNREAD"; }
  printf '%s\n' "$id"
}
