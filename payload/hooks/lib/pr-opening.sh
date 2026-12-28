#!/usr/bin/env bash
#
# lib/pr-opening.sh
# The words of a command that opens a pull request: how many it opens, and the repository, the
# branch and the base the first one names. Sourced by review-before-pr-gate.sh, which judges the
# opening, and by tools/review-before-pr-count.py, which counts past openings by the same reading.
#
# The caller sources lib/merge-target.sh first: the functions of it and of lib/push-scope.sh read
# here are PO_NEEDS.
#
# po_missing
#   Prints the first function of PO_NEEDS that has not loaded, or nothing. A caller asks it once it
#   has sourced this file, since a library of another version can load without one of them.
#
# po_opening_words <command, in the segmented form ps_parse_payload gives>
#   PO_CREATES  how many gh pr create calls of the command open a pull request
#   PO_PRINTS   how many only print (--help, -h or --dry-run) and open nothing
#   PO_REPO     the repository the first opening names, as owner/name, or empty
#   PO_HEAD     the branch the first opening names with --head (or -H), without any owner in
#               front, or empty
#   PO_BASE     the base the first opening names, or empty
#   Returns 2, with no opening and nothing named, while po_missing names a function, since the
#   reading of each command runs through them and without one every command would read as none.
#   A flag's value is read as gh reads it: the next word, or joined to the flag (--head=x, -Hx,
#   -H=x, and behind switches in one word, -dHx), and the word after a flag that takes a value is
#   that flag's, whatever it looks like.
#
# po_gh_lowered <command>
#   Prints the command with each gh that stands as a word of its own in another letter case (GH,
#   Gh, gH) written gh, since the file system a Mac ships with runs gh for all of them and the
#   shared reading knows only the one spelling. A word is what no letter, digit, _ . - touches,
#   and a $ in front makes it a variable's name, which is left. The expression runs twice a line
#   because one pass cannot rewrite two such words with a single character between them. Returns
#   1, printing nothing, when sed fails.
#
# po_checkout_slug <folder> <repository named, as owner/name, or empty>
#   The checkout a pull request of that repository is read from, and the repository as GitHub
#   names it. With a repository named, the folder when it is a checkout of it, else a checkout of
#   it the lessons review has recorded working in (mt_review_checkout); with none, the folder.
#   Sets PO_TOP, the checkout's top folder, and PO_SLUG, the repository named or else the one
#   origin names, empty where origin names no GitHub repository. Returns 1 when no checkout of
#   the named repository is known (MT_REVIEW_DIR is then empty), and 2 when the folder found is
#   not inside a git repository (MT_REVIEW_DIR names it). review-before-pr-gate.sh opens a pull
#   request's lookups here, and review-after-pr-nudge.sh finds the repository it asks gh about.

PO_NEEDS="ps_runs_gh mt_command_segments mt_review_checkout mt_remote_slug"
po_missing() {
  local f
  for f in $PO_NEEDS; do
    declare -F "$f" >/dev/null || { printf '%s' "$f"; return 0; }
  done
}

po_checkout_slug() {
  PO_TOP=""; PO_SLUG=""
  mt_review_checkout "$1" "$2" "" || return 1
  PO_TOP="$(git -C "$MT_REVIEW_DIR" rev-parse --show-toplevel 2>/dev/null)" || { PO_TOP=""; return 2; }
  PO_SLUG="$2"
  [ -n "$PO_SLUG" ] || PO_SLUG="$(cd "$PO_TOP" && mt_remote_slug)"
  [[ "$PO_SLUG" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || PO_SLUG=""
  return 0
}

po_gh_lowered() {
  local out
  # A full stop on a last line of its own keeps the command's own final line breaks. The program
  # is written out twice and the text handed over as a here string, so no pipe runs into it.
  out="$(LC_ALL=C sed -E \
    -e 's/(^|[^A-Za-z0-9_.$-])(GH|Gh|gH)([^A-Za-z0-9_.-]|$)/\1gh\3/g' \
    -e 's/(^|[^A-Za-z0-9_.$-])(GH|Gh|gH)([^A-Za-z0-9_.-]|$)/\1gh\3/g' <<< "$1"$'\n'.)" || return 1
  out="${out%.}"
  printf '%s' "${out%$'\n'}"
}

# Does the gh pr create last read (PS_RUN_ARGS) only print: --help, -h or --dry-run standing as a
# flag of its own? gh hands the word after a flag that takes a value to that flag, whatever it
# looks like (`--title --help` opens a pull request titled --help), and the last spelling of a
# switch wins (`--dry-run --dry-run=false` opens one). So the word counts only where what stands
# before it cannot take it: nothing, a word that is no flag, a flag written with its value
# (--title=T), or one of gh pr create's switches. Any other flag before it, any =value spelling of
# the three, and a bare -- anywhere leave the call read as an opening, the reading that holds more.
# So does any word the shell expands before gh sees it (one holding $ or a backquote): it can
# become a flag that takes the next word, or the switch written off again, so only a call whose
# every word is read as written can be one that only prints.
po__only_prints() {
  local w prev="" hit=1
  for w in ${PS_RUN_ARGS[@]+"${PS_RUN_ARGS[@]}"}; do
    case "$w" in
      *'$'*|*'`'*) return 1 ;;
      --|--help=*|--dry-run=*|-h=*) return 1 ;;
      --help|-h|--dry-run)
        case "$prev" in
          ''|[!-]*|--*=*|-d|--draft|-f|--fill|--fill-first|--fill-verbose|--no-maintainer-edit|-w|--web|-e|--editor|--help|-h|--dry-run) hit=0 ;;
        esac ;;
    esac
    prev="$w"
  done
  return "$hit"
}

# One word of the first opening, read as gh reads it: sets PO__TAKE to how many words it used (1,
# or 2 where the flag's value is the next word) and, for --repo, --head or --base, that value.
# gh pr create's flags that take a value, long and short, and its switches written short.
PO__VALUED_LONG=" --assignee --base --body --body-file --head --label --milestone --project --recover --repo --reviewer --template --title "
PO__VALUED_SHORT="aBbFHlmprRTt"
PO__SWITCH_SHORT="defhw"
po__expands() { case "$1" in *'$'*|*'`'*) return 0 ;; esac; return 1; }
po__switch_written() {
  local switch="$1" value_gh_reads="$2" on=0
  [ "$PO__ARGUMENTS" = 0 ] || return 0
  case "$value_gh_reads" in 1|t|T|TRUE|true|True) on=1 ;; esac
  case "$switch" in
    draft|d) PO_DRAFT="$on" ;;
    web|w) PO_WEB="$on" ;;
  esac
}
po__flag_word() {
  local word_in_flag_place="$1"
  [ "$PO__ARGUMENTS" = 0 ] || return 0
  if po__expands "$word_in_flag_place" && [ -z "$PO_DRAFT_UNREAD" ]; then PO_DRAFT_UNREAD="$word_in_flag_place"; fi
}
po__word() {   # $1 = the word, $2 = the word after it, or empty
  local w="$1" name rest c value=""
  PO__TAKE=1
  case "$w" in
    --) PO__ARGUMENTS=1; return 0 ;;
    --draft=*|--web=*) name="${w%%=*}"; po__switch_written "${name#--}" "${w#*=}"; return 0 ;;
    --*=*)
      name="${w%%=*}"; value="${w#*=}"
      po__flag_word "$name" ;;
    --*)
      name="$w"
      case "$PO__VALUED_LONG" in
        *" $name "*) value="$2"; PO__TAKE=2 ;;
        *)
          case "$w" in
            --draft|--web) po__switch_written "${w#--}" true ;;
            *) po__flag_word "$w" ;;
          esac
          return 0 ;;
      esac ;;
    -?*)
      # Short flags in one word: switches, then at most one flag that takes the rest of the word
      # (after an = written straight behind it, which gh drops), or else the next word.
      rest="${w#-}"; name=""
      while [ -n "$rest" ]; do
        c="${rest:0:1}"; rest="${rest:1}"
        case "$PO__SWITCH_SHORT" in
          *"$c"*)
            case "$rest" in
              =?*) po__switch_written "$c" "${rest#=}"; return 0 ;;
            esac
            po__switch_written "$c" true
            continue ;;
        esac
        case "$PO__VALUED_SHORT" in *"$c"*) ;; *) po__flag_word "$w"; return 0 ;; esac
        name="-$c"
        if [ -n "$rest" ]; then value="${rest#=}"; else value="$2"; PO__TAKE=2; fi
        break
      done
      [ -n "$name" ] || return 0 ;;
    *) po__flag_word "$w"; return 0 ;;
  esac
  case "$name" in
    -R|--repo) PO_REPO="$value" ;;
    -H|--head) PO_HEAD="$value" ;;
    -B|--base) PO_BASE="$value" ;;
  esac
}

po_opening_words() {
  local seg n i segs
  PO_CREATES=0; PO_PRINTS=0; PO_REPO=""; PO_HEAD=""; PO_BASE=""; PO_DRAFT=0; PO_WEB=0; PO_DRAFT_UNREAD=""; PO__ARGUMENTS=0
  [ -z "$(po_missing)" ] || return 2
  segs="$(mt_command_segments "$1")" || return 2
  while IFS= read -r seg; do
    [ -n "$seg" ] || continue
    case "$seg" in *pr*) ;; *) continue ;; esac
    ps_runs_gh "$seg" pr create </dev/null || continue
    if po__only_prints; then PO_PRINTS=$((PO_PRINTS + 1)); continue; fi
    PO_CREATES=$((PO_CREATES + 1))
    [ "$PO_CREATES" -eq 1 ] || continue
    n="${#PS_RUN_ARGS[@]}"; i=0
    while [ "$i" -lt "$n" ]; do
      if [ $((i + 1)) -lt "$n" ]; then po__word "${PS_RUN_ARGS[$i]}" "${PS_RUN_ARGS[$((i + 1))]}"
      else po__word "${PS_RUN_ARGS[$i]}" ""; fi
      i=$((i + PO__TAKE))
    done
  done <<SEGMENTS
$segs
SEGMENTS
  PO_HEAD="${PO_HEAD//[\"\']/}"; PO_BASE="${PO_BASE//[\"\']/}"
  # gh takes the repository as owner/name, with or without the host in front, and the branch as
  # name or owner:name.
  po__repo_named "$PO_REPO"; PO_REPO="$PO__NAMED"
  PO_HEAD="${PO_HEAD##*:}"
}

po__repo_named() {
  PO__NAMED="${1//[\"\']/}"
  PO__NAMED="${PO__NAMED#https://github.com/}"; PO__NAMED="${PO__NAMED#github.com/}"; PO__NAMED="${PO__NAMED%.git}"
}

po__ready_target() {
  local target="${1//[\"\']/}" path
  if po__expands "$target"; then
    [ -n "$PO__R_EXPANDS" ] || PO__R_EXPANDS="$target"
    return 0
  fi
  case "$target" in
    *://*)
      path="${target#*://}"
      case "$path" in
        github.com/*/*/pull/*) path="${path#github.com/}"; PO__R_REPOS+="${path%%/pull/*}"$'\n' ;;
        *) PO__R_REPOS+="$target"$'\n' ;;
      esac ;;
  esac
}

po__ready_read() {
  local w n i arguments=0 value
  PO__R_UNDO=0; PO__R_PRINTS=0; PO__R_REPOS=""; PO__R_EXPANDS=""
  n="${#PS_RUN_ARGS[@]}"; i=0
  while [ "$i" -lt "$n" ]; do
    w="${PS_RUN_ARGS[$i]}"; i=$((i + 1))
    if [ "$arguments" = 1 ]; then po__ready_target "$w"; continue; fi
    case "$w" in
      --) arguments=1 ;;
      --undo) PO__R_UNDO=1 ;;
      --undo=*) case "${w#*=}" in 1|t|T|TRUE|true|True) PO__R_UNDO=1 ;; *) PO__R_UNDO=0 ;; esac ;;
      --help|-h) PO__R_PRINTS=1 ;;
      --repo|-R)
        value=""
        [ "$i" -ge "$n" ] || value="${PS_RUN_ARGS[$i]}"
        i=$((i + 1))
        po__repo_named "$value"; PO__R_REPOS+="$PO__NAMED"$'\n' ;;
      --repo=*) po__repo_named "${w#*=}"; PO__R_REPOS+="$PO__NAMED"$'\n' ;;
      -R?*) value="${w#-R}"; po__repo_named "${value#=}"; PO__R_REPOS+="$PO__NAMED"$'\n' ;;
      -*) if po__expands "$w" && [ -z "$PO__R_EXPANDS" ]; then PO__R_EXPANDS="$w"; fi ;;
      *) po__ready_target "$w" ;;
    esac
  done
  PO__R_MARKS=1
  if [ -z "$PO__R_EXPANDS" ] && { [ "$PO__R_UNDO" = 1 ] || [ "$PO__R_PRINTS" = 1 ]; }; then PO__R_MARKS=0; fi
  return 0
}

po_marks_in_folder() {
  case "$1" in *pr*) ;; *) return 1 ;; esac
  ps_runs_gh "$1" pr ready </dev/null || return 1
  po__ready_read
  [ "$PO__R_MARKS" = 1 ] && [ -z "$PO__R_REPOS" ]
}

po_ready_words() {
  local seg segs
  PO_MARKS=0; PO_MARK_REPOS=""; PO_MARK_UNNAMED=0; PO_MARK_UNREAD=""
  [ -z "$(po_missing)" ] || return 2
  segs="$(mt_command_segments "$1")" || return 2
  while IFS= read -r seg; do
    [ -n "$seg" ] || continue
    case "$seg" in *pr*) ;; *) continue ;; esac
    ps_runs_gh "$seg" pr ready </dev/null || continue
    po__ready_read
    [ "$PO__R_MARKS" = 1 ] || continue
    PO_MARKS=$((PO_MARKS + 1))
    if [ -n "$PO__R_REPOS" ]; then PO_MARK_REPOS+="$PO__R_REPOS"; else PO_MARK_UNNAMED=$((PO_MARK_UNNAMED + 1)); fi
    if [ -z "$PO_MARK_UNREAD" ] && { [ "$PO__R_UNDO" = 1 ] || [ "$PO__R_PRINTS" = 1 ]; }; then PO_MARK_UNREAD="$PO__R_EXPANDS"; fi
  done <<SEGMENTS
$segs
SEGMENTS
}
