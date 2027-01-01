#!/usr/bin/env bash
#
# ar-review-diff.sh: the text a lessons review reads, built from the branch. Which changed files the
# repository marks generated, which are left out of a branch over the cap and how big they are,
# which embedded data is cut out, and the full files appended while the budget lasts.
#
# Sourced, never executed, and only by the files that build a review's diff (lib/pr-review.sh,
# ai-review-on-push.sh), ask which files are generated (lessons-advisory.sh) or ask whether a design
# page is sealed (require-tests-before-push.sh, claude-config#5679). It is kept apart from
# lib/ai-review-common.sh because many hooks source that library, and the Slack drafts gate walks
# every function the library holds again in each of them (claude-config#5550). It needs nothing from
# that library, so it loads on its own. test-ai-review-on-push.sh fails when a file calls a function
# of this one without sourcing it, or sources it without calling one.
#
# Environment:
#   AR_EMBEDDED_MIN       the shortest base64 run cut out of what a review reads (default 1000)
#   AR_EMBEDDED_DATA_MIN  the same right after "data:<type>;base64," (default 100)
#   AR_EMBEDDED_LOG       where each cut is listed, for ar_embedded_note (unset: listed nowhere)

# GENERATED FILES, as the repository itself marks them (claude-config#591). A file .gitattributes
# sends to a merge driver of its own (`merge=<name>`, other than git's built in text, binary and
# union, which hand written files use too) or marks `linguist-generated` is produced from the tree,
# so at twenty lines of context its diff is mostly text nobody wrote: on overture PR #4401 the
# generated project.pbxproj (measured 2026-09-30), 30 added lines, was 145 KB of the 373 KB that put an ordinary branch
# over the review cap. Read from the attributes AT the head being reviewed, never the checkout's,
# which may be on another branch entirely (L398). Prints the changed paths so marked, one per line.
ar_generated_paths() {   # $1 = base, $2 = head, $3.. = pathspecs (none means every file)
  local base="$1" head="$2" names
  shift 2
  names="$(git -c core.quotepath=false diff --name-only "$base" "$head" -- "$@" 2>/dev/null)"
  ar_generated_among "$names" "$head"
}

# Which of the newline separated names in $1 the repository marks generated, one per line in the
# order asked, read from the attributes at commit $2, or from the working tree when $2 is empty (a
# change not yet committed, which is what the push lessons advisory reads for a commit then push,
# claude-config#1525). The one reader of the signal: the push review and the advisory both ask here.
ar_generated_among() {   # $1 = names, $2 = a commit, or empty for the working tree
  local names="$1" attrs
  [ -n "$names" ] || return 0
  if [ -n "${2:-}" ]; then
    # --source needs git 2.40; an older git reads the working tree's attributes instead, which is the
    # checkout rather than the head and is said nowhere, so it is the fallback and not the rule.
    attrs="$(ar__check_attr "$names" --source "$2")" || attrs="$(ar__check_attr "$names")"
  else
    attrs="$(ar__check_attr "$names")"
  fi
  ar__marked_generated "$attrs"
}

# The attributes that mark a file generated, for each of the newline separated names in $1, read
# with any further arguments (--source <commit>) handed to check-attr. NUL separated both ways (-z),
# because check-attr C-quotes a non-ASCII name in its ordinary output whatever core.quotepath says,
# and a quoted name matches no file. Each answer is then three fields, path, attribute, value,
# turned into three lines. pipefail inside, or the status is tr's and a git refusing --source would
# read as an answer and never reach a fallback.
ar__check_attr() {   # $1 = names, $2.. = check-attr options
  local names="$1"
  shift
  (set -o pipefail; printf '%s\n' "$names" | tr '\n' '\0' \
    | git check-attr -z "$@" --stdin linguist-generated merge 2>/dev/null | tr '\0' '\n')
}

# The names an ar__check_attr answer marks generated, one per line, in the order asked.
ar__marked_generated() {   # $1 = ar__check_attr output
  printf '%s\n' "$1" | awk '
    NR % 3 == 1 { p = $0; next }
    NR % 3 == 2 { a = $0; next }
    {
      v = $0
      if (a == "linguist-generated" && (v == "set" || v == "true")) gen[p] = 1
      if (a == "merge" && v !~ /^(unspecified|unset|set|text|binary|union)$/) gen[p] = 1
      if (!(p in seen)) { seen[p] = 1; order[++n] = p }
    }
    END { for (i = 1; i <= n; i++) if (order[i] in gen) print order[i] }'
}

# A size as the review's messages give it, "812 bytes" or "145.3 KB": one awk function, so the file
# list, the start line, the verdict and the nudge cannot spell one size two ways.
AR_AWK_SIZE='function size(b) { return b >= 1024 ? sprintf("%d.%d KB", int(b / 1024), int((b % 1024) * 10 / 1024)) : sprintf("%d bytes", b) }'
ar_size_text() {   # $1 = bytes
  case "$1" in ''|*[!0-9]*) printf 'an unknown size'; return ;; esac
  awk -v b="$1" "$AR_AWK_SIZE"' BEGIN { printf "%s", size(b) }'
}

# The one sentence naming what a pull request review left out (claude-config#583), from the
# "<bytes><TAB><path><TAB><kind><TAB><why>" rows lib/pr-review.sh writes beside the review as
# <review>.leftout. Largest first, by name only while the names stay under 1,500 characters and ten
# files, then how many more and the file holding them all: a branch with hundreds of fixtures must
# not push a refusal past the 10,000 character hook output cap, which cuts it silently so the first
# names read as the whole list (L351). Prints nothing when nothing was left out. Every surface that
# reports a review prints it (the gate's verdicts and the start line; the nudge no longer reports
# these reviews, claude-config#1090), so none reports a review without saying what it did not
# read. A review refused as too large never ran, so for that outcome ($2) it says what WOULD have
# been left out, never that a review left it out (L11).
#
# The sorted rows reach awk as a here-string rather than through a pipe (claude-config#1120): the
# program starts with $AR_AWK_SIZE, so the pipefail check cannot read all of it and names a pipe
# into it as unjudged. A here-string has no writer that awk could leave behind.
ar_left_out_note() {   # $1 = the .leftout file, $2 = the review's status
  [ -s "$1" ] || return 0
  local rows
  rows="$(LC_ALL=C sort -t "$(printf '\t')" -k1,1nr "$1" 2>/dev/null)"
  LC_ALL=C awk -F '\t' -v file="$1" -v max=10 -v chars=1500 -v status="${2:-}" "$AR_AWK_SIZE"'
    NF >= 4 && $2 != "" {
      n++; total += $1
      item = $2 " (" $4 ", " size($1) ")"
      if (shown < max && length(list) + length(item) <= chars) { list = list (list == "" ? "" : "; ") item; shown++ }
    }
    END {
      if (!n) exit
      more = (n > shown) ? sprintf("%s%d %s, all listed in %s", shown ? "; and " : "", n - shown, shown ? "more" : "file(s)", file) : ""
      if (status == "too-large")
        printf "Would have been left out of the review as proven to need no reading, had the rest fitted: %d file(s), %s in all: %s%s.\n", n, size(total), list, more
      else
        printf "Not read by this review: %d file(s), %s in all, left out because the branch was over the size cap and each is proven to need no reading: %s%s.\n", n, size(total), list, more
    }' <<< "$rows"
}

# FILES A REVIEW OVER THE CAP MAY LEAVE OUT, because each is PROVEN to need no reading
# (claude-config#583). Slate PR #2794 was refused at 314 KB when 219 KB of it was one regenerated
# test fixture, and on 2026-10-08 four claude-config branches went over the cap (315 to 472 KB)
# mostly on byte for byte copies of mod-kit's readers. Prints "<path><TAB><kind><TAB><reason>" for
# each file changed between $1 and $2 that is one of:
#   generated   marked so by .gitattributes (ar_generated_paths' rule) at BOTH the base and the
#               head, so a branch cannot excuse its own file from review by adding the mark in the
#               same branch; a git that cannot read attributes from a commit proves nothing
#   fixture     a data file (json, jsonl, ndjson, csv, tsv, xml, txt) under a fixtures or
#               __fixtures__ folder; code there (a script, a test) is read like any other
#   copy        <prefix>mods/<mod>/tests/mod-kit/<path> whose content at the head is byte for byte
#               that of <prefix>mods/mod-kit/<path> at the head (the copy that
#               tools/check-mod-shared-parts.sh holds identical), proven here by comparing the two
#               blobs, never by trusting that check
#   design      a settled design round page (claude-config#1696): an HTML file under docs/design at
#               the repository's top, the place the design round guard calls a settled design's
#               (isDesignRecord), whose text at the head the design rounds skill's own check,
#               design_file.py --sealed (#1524), answers "sealed": exactly what make-settled.py wrote,
#               the captured product page with the round drawn in, settled by Dan. Slate's #4212 was
#               refused whole for one 521 KB page. The seal proves the text is unchanged since it was
#               sealed, on either Mac; it does not prove who sealed it, since anyone can compute the
#               hash, so a page is left out only on a branch over the cap, and named wherever the
#               review is reported. A hand edited or unsealed page, or one the check cannot be run on
#               (no python3, no design_file.py, an older one that answers in another shape), is read.
# Anything not proven is not printed, and so is read: an unproven file is never left out (L93).
AR_FIXTURE_DATA_RE='(^|/)(fixtures|__fixtures__)/(.*/)?[^/]+\.(json|jsonl|ndjson|csv|tsv|xml|txt)$'
AR_MODKIT_COPY_RE='^(.*/)?mods/([^/]+)/tests/mod-kit/(.+)$'
AR_DESIGN_RECORD_RE='^[Dd][Oo][Cc][Ss]/[Dd][Ee][Ss][Ii][Gg][Nn]/[^/].*\.[Hh][Tt][Mm][Ll]?$'
# The skill's check, beside these hooks in the checkout (payload/skills) and once installed
# (~/.claude/skills) alike, and no setting points it anywhere else: one would let a caller name a
# program that calls every page sealed, so a branch over the cap skips reading any docs/design page,
# and a marker gating it stops nothing, since whoever sets one can set the other. A test of another
# checker sources a copy of this lib with its stand-in beside it
# (test-pr-review-base-and-left-out.sh). Made absolute here, by parameter expansion and builtins only
# (test-lib-self-locate.sh), because a caller may cd before asking (the lessons advisory reads from
# the repository's top).
AR_COMMON_DIR="${BASH_SOURCE[0]%/*}"; [ "$AR_COMMON_DIR" != "${BASH_SOURCE[0]}" ] || AR_COMMON_DIR=.
AR_COMMON_DIR="$(cd "${AR_COMMON_DIR:-/}" 2>/dev/null && pwd)"

# Whether the file at $2 in commit $1 is a settled design exactly as make-settled.py sealed it. Only
# an exit 0 that says "sealed" counts, as the design round guard reads it: a design_file.py from
# before #1524 ignores --sealed and exits 0 saying nothing.
ar__design_sealed() {   # $1 = commit, $2 = path
  local py="$AR_COMMON_DIR/../../skills/design-rounds/design_file.py" out
  [ -f "$py" ] || return 1
  out="$(git show "$1:$2" 2>/dev/null | python3 -I "$py" --sealed 2>/dev/null)" || return 1
  [ "$out" = sealed ]
}
ar_sealed_design_page() {   # $1 = commit or tree, $2 = path
  [[ "$2" =~ $AR_DESIGN_RECORD_RE ]] && [[ "/$2/" != */../* ]] && ar__design_sealed "$1" "$2"
}
ar_left_out_candidates() {   # $1 = base, $2 = head
  local base="$1" head="$2" names gen p src a b
  names="$(git -c core.quotepath=false diff --name-only "$base" "$head" 2>/dev/null)"
  [ -n "$names" ] || return 0
  gen="$(ar_generated_paths "$base" "$head")"
  if [ -n "$gen" ]; then
    # Marked at the base too, read from the base commit itself, or it is not proven.
    if gen="$(ar__check_attr "$gen" --source "$base")"; then gen="$(ar__marked_generated "$gen")"; else gen=""; fi
  fi
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "
$gen
" in *"
$p
"*) printf '%s\tgenerated\tmarked generated in .gitattributes\n' "$p"; continue ;; esac
    if [[ "$p" =~ $AR_FIXTURE_DATA_RE ]]; then
      printf '%s\tfixture\tfixture data\n' "$p"; continue
    fi
    if ar_sealed_design_page "$head" "$p"; then
      printf '%s\tdesign\ta settled design round page, sealed by make-settled.py\n' "$p"; continue
    fi
    if [[ "$p" =~ $AR_MODKIT_COPY_RE ]] && [ "${BASH_REMATCH[2]}" != "mod-kit" ]; then
      src="${BASH_REMATCH[1]}mods/mod-kit/${BASH_REMATCH[3]}"
      a="$(git rev-parse -q --verify "$head:$p" 2>/dev/null)"
      b="$(git rev-parse -q --verify "$head:$src" 2>/dev/null)"
      if [ -n "$a" ] && [ "$a" = "$b" ]; then
        printf '%s\tcopy\tidentical to %s\n' "$p" "$src"; continue
      fi
    fi
  done <<NAMES
$names
NAMES
}

# THE SIZE OF EACH CANDIDATE a review over its cap may leave out (claude-config#5410): exactly what
# one `git diff -- :(literal)<path>` of that file alone prints, at no context for a generated file
# and twenty lines otherwise, which is what decides the files put back. Measured from one git diff
# per context plus one `--raw` listing, never one git per file, which is the cost on a branch of many
# data files. Each pass is cut back into files at the header git
# starts every file with, in the order --raw lists them; a file whose type changes (a file made a
# symlink) is printed as a delete and an add, two headers. Where that cut cannot be trusted, every
# size is measured one file at a time instead: a git that failed; a path the pass printed that is
# not a candidate, or that sits under one (a file made a folder of its name, whose diff also prints
# the folder's files); a header count other than the one expected, or bytes outside every header (a
# submodule shown as a log, an external diff, text that converts to no change).
# Prints "<bytes><TAB><path><TAB><kind><TAB><why>" for each row of $3, in its order.
ar_left_out_sizes() {   # $1 = base, $2 = head, $3 = rows from ar_left_out_candidates
  local base="$1" head="$2" cands="$3" p kind why tmp ok=1 b20 b0
  local -a all=() gen=() rest=()
  while IFS=$'\t' read -r p kind why; do
    [ -n "$p" ] || continue
    all+=(":(literal)$p")
    if [ "$kind" = generated ]; then gen+=(":(literal)$p"); else rest+=(":(literal)$p"); fi
  done <<< "$cands"
  [ "${#all[@]}" -gt 0 ] || return 0
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/ar-sizes.XXXXXX" 2>/dev/null)" || tmp=""
  if [ -n "$tmp" ] && [ -d "$tmp" ]; then
    printf '%s\n' "$cands" > "$tmp/cands"
    : > "$tmp/u20"; : > "$tmp/u0"
    git -c core.quotepath=false diff --raw --no-renames "$base" "$head" -- "${all[@]}" > "$tmp/raw" 2>/dev/null || ok=0
    [ "$ok" = 0 ] || [ "${#rest[@]}" -eq 0 ] || git diff --no-color --no-renames -U20 "$base" "$head" -- "${rest[@]}" > "$tmp/u20" 2>/dev/null || ok=0
    [ "$ok" = 0 ] || [ "${#gen[@]}" -eq 0 ] || git diff --no-color --no-renames -U0 "$base" "$head" -- "${gen[@]}" > "$tmp/u0" 2>/dev/null || ok=0
    b20="$(wc -c < "$tmp/u20" | tr -d '[:space:]')"; b0="$(wc -c < "$tmp/u0" | tr -d '[:space:]')"
    if [ "$ok" = 1 ] && LC_ALL=C awk -v cf="$tmp/cands" -v rf="$tmp/raw" -v f20="$tmp/u20" -v f0="$tmp/u0" -v b20="${b20:-x}" -v b0="${b0:-x}" '
      function last_slash(s,   i, j) { j = 0; while ((i = index(substr(s, j + 1), "/")) > 0) j += i; return j }
      FILENAME == cf {
        t = index($0, "\t"); if ($0 == "" || t == 1) next
        p = (t ? substr($0, 1, t - 1) : $0)
        n++; path[n] = p; row[n] = $0; cand[p] = 1; size[p] = 0
        grp[p] = (split($0, f, "\t") >= 2 && f[2] == "generated") ? "g" : "r"
        next
      }
      FILENAME == rf {
        t = index($0, "\t"); if (!t) { bad = 1; next }
        p = substr($0, t + 1)
        if (substr(p, 1, 1) == "\"" || !(p in cand)) { bad = 1; next }
        for (q = p; (i = last_slash(q)) > 0; ) { q = substr(q, 1, i - 1); if (q in cand) bad = 1 }
        split(substr($0, 2, t - 2), m, " ")
        k = (m[1] != "000000" && m[2] != "000000" && substr(m[1], 1, 3) != substr(m[2], 1, 3)) ? 2 : 1
        for (j = 0; j < k; j++) owner[grp[p], ++want[grp[p]]] = p
        next
      }
      {
        g = (FILENAME == f0) ? "g" : "r"
        if (substr($0, 1, 11) == "diff --git ") {
          if (++seen[g] > want[g]) { bad = 1; next }
          cur[g] = owner[g, seen[g]]
        } else if (!seen[g]) { bad = 1; next }
        size[cur[g]] += length($0) + 1; got[g] += length($0) + 1
      }
      END {
        if (bad || seen["r"] + 0 != want["r"] + 0 || seen["g"] + 0 != want["g"] + 0) exit 1
        if (got["r"] + 0 != b20 || got["g"] + 0 != b0) exit 1
        for (i = 1; i <= n; i++) printf "%d\t%s\n", size[path[i]], row[i]
      }' "$tmp/cands" "$tmp/raw" "$tmp/u20" "$tmp/u0" > "$tmp/out" 2>/dev/null; then
      cat "$tmp/out"; rm -rf "$tmp"; return 0
    fi
    rm -rf "$tmp"
  fi
  ar__left_out_sizes_each "$base" "$head" "$cands"
}

# The same sizes, one git diff per file: what ar_left_out_sizes falls back to where one pass cannot
# be cut into files it can trust.
ar__left_out_sizes_each() {   # $1 = base, $2 = head, $3 = rows from ar_left_out_candidates
  local p kind why b
  while IFS=$'\t' read -r p kind why; do
    [ -n "$p" ] || continue
    case "$kind" in
      generated) b="$(git diff --no-color -U0 "$1" "$2" -- ":(literal)$p" 2>/dev/null | wc -c | tr -d '[:space:]')" ;;
      *) b="$(git diff --no-color -U20 "$1" "$2" -- ":(literal)$p" 2>/dev/null | wc -c | tr -d '[:space:]')" ;;
    esac
    printf '%s\t%s\t%s\t%s\n' "${b:-0}" "$p" "$kind" "$why"
  done <<< "$3"
}

# EMBEDDED BASE64 IS LEFT OUT of what a review reads (claude-config#2307). The branch behind #2088
# was 6.2 MB of diff, almost all of it image data in saved design captures, and was refused whole
# over content no reviewer can read. Reads stdin, writes stdout. With no argument stdin is a git diff:
# only content lines are touched (hunk counts decide what is content, so a removed line starting
# "--- a/" is content), their one character prefix is kept out of the run, and a line is named by
# its line in the head, or "of the base" for a removed one. With a path, stdin is that file's full
# text. Each run of base64 characters is replaced by "[base64 left out of this review: <size>,
# <path> line <n>]" when it is AR_EMBEDDED_MIN (1,000) or more long, or AR_EMBEDDED_DATA_MIN (100)
# or more right after "data:<type>;base64,", whose prefix stays visible. Measured over every first
# parent commit of four repositories (6,040): no run that was not a data URI's payload reached 109
# characters, and the data URI payloads under 100 were test fixtures whose few bytes are the test.
# With AR_EMBEDDED_LOG set, each replacement appends "<bytes><TAB><path><TAB>line <n>[ of the
# base]" to it, for ar_embedded_note. Linear in the line: runs are bracketed by one gsub and split,
# never cut out one substr at a time, so a 6 MB line costs one pass; a line shorter than the
# smaller minimum is printed untouched, and a line already holding the bracket bytes is too.
AR_EMBEDDED_MIN="${AR_EMBEDDED_MIN:-1000}"
AR_EMBEDDED_DATA_MIN="${AR_EMBEDDED_DATA_MIN:-100}"
ar_elide_embedded() {   # [$1 = the path whose full text stdin is]
  LC_ALL=C awk -v plain="${1:-}" -v min="$AR_EMBEDDED_MIN" -v dmin="$AR_EMBEDDED_DATA_MIN" -v logf="${AR_EMBEDDED_LOG:-}" "$AR_AWK_SIZE"'
    BEGIN { least = (dmin < min) ? dmin : min }
    function datauri(recent) { return recent ~ /data:[^;,"'"'"' ]*(;[^;,"'"'"' ]*)*;base64,$/ }
    function elide(s, path, where,   n, parts, i, recent, hit, len, note) {
      if (length(s) < least || index(s, "\001") || index(s, "\002")) return s
      gsub(/[A-Za-z0-9+\/]+=*/, "\001&\002", s)
      n = split(s, parts, /[\001\002]/)
      recent = ""; hit = 0
      for (i = 1; i <= n; i++) {
        keep[i] = 1
        if (i % 2 == 0) {
          len = length(parts[i])
          if (len >= min || (len >= dmin && datauri(recent))) { keep[i] = 0; hit = 1 }
        }
        recent = recent parts[i]
        if (length(recent) > 120) recent = substr(recent, length(recent) - 119)
      }
      if (!hit) { gsub(/[\001\002]/, "", s); return s }
      s = ""
      for (i = 1; i <= n; i++) {
        if (keep[i]) { printf "%s", parts[i]; continue }
        len = length(parts[i])
        printf "[base64 left out of this review: %s, %s %s]", size(len), path, where
        if (logf != "") printf "%d\t%s\t%s\n", len, path, where >> logf
      }
      return "\001"
    }
    function emit(prefix, s, path, where,   r) {
      if (length(s) < least) { print prefix s; return }
      printf "%s", prefix
      r = elide(s, path, where)
      if (r == "\001") printf "\n"; else print r
    }
    plain != "" { emit("", $0, plain, "line " NR); next }
    (ob > 0 || nb > 0) && /^[ +-]/ {
      c = substr($0, 1, 1)
      if (c == " ") { o++; n++; ob--; nb--; w = "line " n }
      else if (c == "-") { o++; ob--; w = "line " o " of the base" }
      else { n++; nb--; w = "line " n }
      emit(c, substr($0, 2), path, w); next
    }
    /^diff --git / { path = ""; ob = nb = 0 }
    /^--- a\// { path = substr($0, 7) }
    /^\+\+\+ b\// { path = substr($0, 7) }
    /^@@ -[0-9]/ {
      split(substr($2, 2), a, ","); o = a[1] - 1; ob = (2 in a) ? a[2] + 0 : 1
      split(substr($3, 2), a, ","); n = a[1] - 1; nb = (2 in a) ? a[2] + 0 : 1
    }
    { print }
    END { if (logf != "") close(logf) }'
}

# The one sentence naming the embedded base64 a review did not read, from the rows ar_elide_embedded
# logged, deduplicated into <review>.embedded by lib/pr-review.sh. Largest first, under the same ten
# names and 1,500 characters as ar_left_out_note, for the same reason. Prints nothing when none.
ar_embedded_note() {   # $1 = the .embedded file, $2 = the review's status
  [ -s "$1" ] || return 0
  local rows
  rows="$(LC_ALL=C sort -t "$(printf '\t')" -k1,1nr "$1" 2>/dev/null)"
  LC_ALL=C awk -F '\t' -v file="$1" -v max=10 -v chars=1500 -v status="${2:-}" "$AR_AWK_SIZE"'
    NF >= 3 && $2 != "" {
      n++; total += $1
      item = $2 " " $3 " (" size($1) ")"
      if (shown < max && length(list) + length(item) <= chars) { list = list (list == "" ? "" : "; ") item; shown++ }
    }
    END {
      if (!n) exit
      more = (n > shown) ? sprintf("%s%d %s, all listed in %s", shown ? "; and " : "", n - shown, shown ? "more" : "run(s)", file) : ""
      printf "%s %d run(s) of embedded base64, %s in all, which no reviewer can read as text, the code around each still read: %s%s.\n", (status == "too-large" ? "Would have been left out of the review:" : "Not read by this review:"), n, size(total), list, more
    }' <<< "$rows"
}

# The review diff: every file at -U20, except the generated ones, which follow under a header saying
# so, at -U0, every changed line and none of the context (claude-config#591). Printed to stdout, with
# embedded base64 left out (ar_elide_embedded, #2307), so every size measured from it is too.
ar_review_diff() {   # $1 = generated paths (newline list, from ar_generated_paths), $2 = base, $3 = head, $4.. = pathspecs
  local gen="$1" base="$2" head="$3" p short rc=0
  local -a excl=() incl=()
  shift 3
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    excl+=(":(exclude,literal)$p"); incl+=(":(literal)$p")
  done <<GEN
$gen
GEN
  # A failure of git or of the filter is the diff's failure: a part read is never passed as whole.
  local -a st
  git diff --no-color -U20 "$base" "$head" -- "$@" ${excl[@]+"${excl[@]}"} | ar_elide_embedded; st=("${PIPESTATUS[@]}")
  [ "${st[0]}" -eq 0 ] || rc="${st[0]}"; [ "${st[1]}" -eq 0 ] || rc="${st[1]}"
  [ "${#incl[@]}" -gt 0 ] || return "$rc"
  short="$(git rev-parse --short "$head" 2>/dev/null || printf '%s' "$head")"
  printf '\n===== GENERATED FILES (marked so by .gitattributes at %s): only the changed lines, no context, and their full text is left out: %s =====\n' \
    "$short" "$(printf '%s\n' "$gen" | sed '/^$/d' | paste -sd ' ' -)"
  git diff --no-color -U0 "$base" "$head" -- "${incl[@]}" | ar_elide_embedded; st=("${PIPESTATUS[@]}")
  [ "${st[0]}" -eq 0 ] || rc="${st[0]}"; [ "${st[1]}" -eq 0 ] || rc="${st[1]}"
  return "$rc"
}

# Appends the full text at $3 of each file changed between $2 and $3 (added or modified, matching the
# pathspecs after $5, or every file when none are given) to $1, smallest first, while $4 bytes of
# budget last. Prints "<files in> <files out> <names left out>" for the caller's start line. Moved
# here from ai-review-on-push.sh when the pull request review needed the same context (#560): two
# copies of "which files fit" would drift (L613). Smallest first, because a change touching one
# large generated file and five small real ones should still show the five, and a file that does
# not fit is named rather than silently absent (L98).
ar_append_full_files() {   # $1 = input file, $2 = base, $3 = head, $4 = byte budget, $5.. = pathspecs
  local out="$1" base="$2" head="$3" budget="$4" line fsize f in=0 left=0 names="" short gen st=()
  shift 4
  short="$(git rev-parse --short "$head" 2>/dev/null || printf '%s' "$head")"
  # A generated file's full text is the bulk ar_review_diff exists to leave out (claude-config#591),
  # and its header already says so, so it is skipped here rather than counted as not fitting.
  gen="$(ar_generated_paths "$base" "$head" "$@")"
  local loop_input
  loop_input="$(git -c core.quotepath=false diff --name-only --diff-filter=AM "$base" "$head" -- "$@" 2>/dev/null \
           | while IFS= read -r f; do [ -n "$f" ] && printf '%s %s\n' "$(git cat-file -s "$head:$f" 2>/dev/null || echo x)" "$f"; done \
           | sort -n)" || true
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    fsize="${line%% *}"; f="${line#* }"
    case "$fsize" in ''|*[!0-9]*) continue ;; esac
    case "
$gen
" in *"
$f
"*) continue ;; esac
    # Measured and appended with embedded base64 left out (#2307), so a page whose bulk is image
    # data is read for its code. Only text over the budget is filtered to measure it: the filtered
    # text is never longer, so one already under the budget fits as it is.
    if [ "$fsize" -gt "$budget" ]; then
      fsize="$(git show "$head:$f" 2>/dev/null | AR_EMBEDDED_LOG= ar_elide_embedded "$f" | wc -c | tr -d '[:space:]')"
    fi
    if [ "$fsize" -le "$budget" ] \
       && { printf '\n\n===== FULL FILE at %s: %s =====\n' "$short" "$f"; git show "$head:$f" | ar_elide_embedded "$f"
            st=("${PIPESTATUS[@]}"); [ "${st[0]}" -eq 0 ] && [ "${st[1]}" -eq 0 ]; } >> "$out" 2>/dev/null; then
      budget=$((budget - fsize)); in=$((in + 1))
    else
      left=$((left + 1)); names="$names $f"
    fi
  done <<LOOP_INPUT
$loop_input
LOOP_INPUT
  printf '%s %s%s' "$in" "$left" "$names"
}
