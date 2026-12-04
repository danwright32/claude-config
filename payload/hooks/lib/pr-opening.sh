#!/usr/bin/env bash
#
# lib/pr-opening.sh
# The words of a command that opens a pull request: how many it opens, and the repository, the
# branch and the base the first one names. Sourced by review-before-pr-gate.sh, which judges the
# opening, and by tools/review-before-pr-count.py, which counts past openings by the same reading.
#
# The caller sources lib/merge-target.sh first (ps_runs_gh and mt_command_segments are read here).
#
# po_opening_words <command, in the segmented form ps_parse_payload gives>
#   PO_CREATES  how many gh pr create calls of the command open a pull request
#   PO_PRINTS   how many only print (--help, -h or --dry-run) and open nothing
#   PO_REPO     the repository the first opening names, as owner/name, or empty
#   PO_HEAD     the branch the first opening names with --head, without any owner in front, or empty
#   PO_BASE     the base the first opening names, or empty
#
# po_gh_lowered <command>
#   Prints the command with each gh that stands as a word of its own in another letter case (GH,
#   Gh, gH) written gh, since the file system a Mac ships with runs gh for all of them and the
#   shared reading knows only the one spelling. A word is what no letter, digit, _ . - touches,
#   and a $ in front makes it a variable's name, which is left. The expression runs twice a line
#   because one pass cannot rewrite two such words with a single character between them. Returns
#   1, printing nothing, when sed fails.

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

po_opening_words() {
  local seg n i w next
  PO_CREATES=0; PO_PRINTS=0; PO_REPO=""; PO_HEAD=""; PO_BASE=""
  while IFS= read -r seg; do
    [ -n "$seg" ] || continue
    case "$seg" in *pr*) ;; *) continue ;; esac
    ps_runs_gh "$seg" pr create </dev/null || continue
    if po__only_prints; then PO_PRINTS=$((PO_PRINTS + 1)); continue; fi
    PO_CREATES=$((PO_CREATES + 1))
    [ "$PO_CREATES" -eq 1 ] || continue
    n="${#PS_RUN_ARGS[@]}"; i=0
    while [ "$i" -lt "$n" ]; do
      w="${PS_RUN_ARGS[$i]}"; next=""
      [ $((i + 1)) -lt "$n" ] && next="${PS_RUN_ARGS[$((i + 1))]}"
      case "$w" in
        -R|--repo) PO_REPO="$next" ;;
        --repo=*) PO_REPO="${w#--repo=}" ;;
        -H|--head) PO_HEAD="$next" ;;
        --head=*) PO_HEAD="${w#--head=}" ;;
        -B|--base) PO_BASE="$next" ;;
        --base=*) PO_BASE="${w#--base=}" ;;
      esac
      i=$((i + 1))
    done
  done <<SEGMENTS
$(mt_command_segments "$1")
SEGMENTS
  PO_REPO="${PO_REPO//[\"\']/}"; PO_HEAD="${PO_HEAD//[\"\']/}"; PO_BASE="${PO_BASE//[\"\']/}"
  # gh takes the repository as owner/name, with or without the host in front, and the branch as
  # name or owner:name.
  PO_REPO="${PO_REPO#https://github.com/}"; PO_REPO="${PO_REPO#github.com/}"; PO_REPO="${PO_REPO%.git}"
  PO_HEAD="${PO_HEAD##*:}"
}
