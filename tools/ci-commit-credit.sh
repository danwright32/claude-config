#!/usr/bin/env bash
# ci-commit-credit.sh: fail when a commit a pull request adds credits Claude as an author
# (claude-config#4173).
#
#   bash tools/ci-commit-credit.sh <base> <head>
#
# Run inside a checkout that holds both commits and the history between them. It reads every commit
# reachable from <head> and not from <base>, which for a pull request's base and head is exactly
# what the pull request adds, and nothing already on the base.
#
# WHY IT RUNS IN CI. On the Macs one setting keeps credit to Claude off commits and pull requests,
# and no hook checks it. A session that runs anywhere else (a cloud thread loads none of the Mac's
# setup) writes the credit, and GitHub copies it onto main when the pull request is squashed. This
# is the one place every pull request passes through whatever made its commits.
#
# A commit credits Claude when any of these holds, read without regard to case:
#   - a line of its message is a co-author trailer whose value names Claude;
#   - a line of its message opens, behind any marks, with the harness's "made with" or "made by"
#     sentence naming Claude Code;
#   - its author or its committer names Claude, since a squash writes a commit's author onto main
#     as a co-author.
# A value NAMES CLAUDE when it holds the maker's own name, or holds Claude's name anywhere but at
# the start of this repository's name. The sync commits under a name that starts with the same
# letters, and GitHub has written that name as a co-author on main, so it has to pass.
# A session link line is not credit and passes, as does prose that mentions any of the above.
#
# Exit 0  every commit was read and none credits Claude; the count read is said.
#      1  at least one does. Each is named with the line or the name that does it.
#      2  nothing could be read (an argument missing, no repository, a commit this checkout does
#         not hold, or a range holding no commit). Said in its own words, and never a pass.
#
# Every line printed about a commit opens with this tool's own words, so nothing a commit says can
# reach the runner as a workflow command. On the runner one error is raised beside the log, holding
# commit ids only.
#
# The words searched for are assembled from pieces, so this file holds no credit line whole.
set -uo pipefail

unread(){ printf 'ci-commit-credit: %s, so no commit was read and nothing was checked.\n' "$1"; exit 2; }

[ "$#" -eq 2 ] || unread "it takes a base commit and a head commit and was handed $# argument(s)"
base="$1"; head="$2"
git rev-parse --git-dir > /dev/null 2>&1 || unread "it was not run inside a git repository"
for c in "$base" "$head"; do
  git cat-file -e "${c}^{commit}" 2> /dev/null || unread "this checkout does not hold the commit $c"
done
base="$(git rev-parse --verify --quiet "${base}^{commit}")" && head="$(git rev-parse --verify --quiet "${head}^{commit}")" \
  || unread "git could not name the two commits it was handed"

# One record per commit, a control character apart, with the fields another apart: id, author,
# committer, subject, then the whole message.
log="$(git log --format='%x01%H%x02%an <%ae>%x02%cn <%ce>%x02%s%x02%B' "$base..$head")" \
  || unread "git could not list the commits between $base and $head"

who='clau''de'
house='anthro''pic'
trailer='co-authored''-by'
made='genera''ted'

printf '%s\n' "$log" | LC_ALL=C awk \
  -v who="$who" -v house="$house" -v trailer="$trailer" -v made="$made" \
  -v base="${base:0:12}" -v head="${head:0:12}" -v on_runner="${GITHUB_ACTIONS:-}" '
  function names(s,   t, i) {
    t = tolower(s)
    if (index(t, house)) return 1
    while ((i = index(t, who)) > 0) {
      if (substr(t, i + length(who), 7) != "-config") return 1
      t = substr(t, i + length(who))
    }
    return 0
  }
  function shown(s) {
    gsub(/\r/, "", s)
    if (length(s) > 300) s = substr(s, 1, 300) " [cut at 300 characters]"
    return s
  }
  BEGIN { RS = "\001"; FS = "\002"; read = 0; bad = 0; detail = ""; ids = "" }
  $1 == "" || $1 ~ /^[ \t\n]*$/ { next }
  {
    read++
    found = ""
    lines = split($5, L, "\n")
    for (k = 1; k <= lines; k++) {
      low = tolower(L[k])
      if (low ~ ("^[ \t]*" trailer "[ \t]*:")) {
        if (names(substr(L[k], index(L[k], ":") + 1))) found = found "    message line " k ": " shown(L[k]) "\n"
      } else if (low ~ ("^[^a-z]*" made " (with|by)[^a-z]*" who " code")) {
        found = found "    message line " k ": " shown(L[k]) "\n"
      }
    }
    if (names($2)) found = found "    author: " shown($2) "\n"
    if (names($3)) found = found "    committer: " shown($3) "\n"
    if (found != "") {
      bad++
      id = substr($1, 1, 12)
      detail = detail "  commit " id " \"" shown($4) "\"\n" found
      ids = ids (ids == "" ? "" : ", ") id
    }
  }
  END {
    if (read == 0) {
      print "ci-commit-credit: no commit lies between " base " and " head ", so no commit was read and nothing was checked. A pull request always adds at least one, so this is the range being wrong, never a pass."
      exit 2
    }
    if (bad == 0) {
      print "ci-commit-credit: " read " commit(s) read between " base " and " head ", and none credits Claude as an author."
      exit 0
    }
    print "CREDITS CLAUDE: " bad " of " read " commit(s) this pull request adds credit Claude as an author. This repository never does, in a commit message or in the name a commit is made under (payload/CLAUDE.md, \"Git & Authorship\"), and GitHub copies both onto main when the pull request is squashed."
    printf "%s", detail
    print "A Claude-Session: line is not credit and passes."
    print "To clear this the commit has to leave the pull request. Start a new branch from main, make the same changes there as commits without those lines and under your own git name, and open a new pull request from that branch."
    if (on_runner == "true") print "::error title=A commit credits Claude as an author::" bad " of " read " commit(s) this pull request adds credit Claude as an author (" ids "). The log of this step names each line."
    exit 1
  }'
