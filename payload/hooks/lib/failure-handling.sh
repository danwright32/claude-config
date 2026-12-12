#!/usr/bin/env bash
#
# failure-handling.sh: does this added code HANDLE FAILURE? (claude-config#1477)
#
# The one predicate behind every gate that asks whether a change touches error handling or a retry:
#   lessons-advisory.sh          the "error path returning empty" and "retry or failure handling"
#                                triggers (fh_catch, fh_retry)
#   require-tests-before-push.sh the judge's failure path SPECIAL CASE is told which files these are
#                                (fh_files)
#   lib/ai-review-run.py         the lessons review is told the same list (`failure-handling.sh files`)
#   lessons-advisory.sh          its background work and fixed wait triggers read fh_code_only too
#                                (claude-config#1540), so every advisory trigger that matches words
#                                in code reads the same code
#
# WHY IT EXISTS. On 2026-10-21 Bidspoke PR #2630 was held because a test file was "new retry or
# failure-handling logic" needing a failure path test. The file held none: the advisory's word list
# matched `retries_assumed: 2`, a field of a mocked response, and the file's other candidate was a
# select option labelled 'Fail the run'. A word list cannot tell a word from a construct, and each
# gate kept its own idea of the question, so they disagreed without anyone seeing it (L261, L370).
#
# WHAT IT JUDGES. Code constructs, read from the added lines with string literal CONTENTS and
# comments removed (fh_code_only), by the file's language:
#   catch     catch (...) / catch { / .catch( / Swift catch let|var|is / Python except ...: / Ruby rescue
#   retry     an identifier naming a retry (withRetry, MAX_RETRIES, mt_retry_read), backoff,
#             exponential, maxAttempts, a loop over attempts or tries, exponent arithmetic on an attempt
#   errors    throw / raise, try { / try: / try? / try!, err != nil, if (err|error), .ok, a status or
#             return code compared, onError, and in shell `|| {` `|| exit|return`, `if !`, `$?`, trap
# fh_handles_failure is any of the three; the advisory asks the narrower two by name.
#
# ONE EXEMPTION, in test files only: a retry word that appears only as a KEY given a LITERAL value
# (`retries_assumed: 2,`) is fixture data. The same key in source still counts, because there it is
# configuration of real behaviour (a Playwright config's `retries: 2`), and a real retry call in a
# test file (`await retry(...)`) still counts, because it is code (L104).
#
# A non empty string keeps one placeholder character (`"x"` reads as `"S"`), so `return "x"` is never
# mistaken for the empty `return ""` the advisory's error path trigger looks for.
#
# WHAT IT CANNOT SEE. Added lines arrive without the lines around them, so the hunk can begin inside
# a docstring, block comment or template opened above it. The close of one is recognised (a lone or
# trailing triple quote, a */, a ` * ` comment line) so it does not swallow the code after it, which
# it did on two real commits before this was handled; a docstring's middle lines, a heredoc body, and
# code embedded in a string (a page or a browser script held as data) are read wrongly, the first two
# as code (erring toward firing) and the last as data. Prose files (.md, .txt, .rst, .adoc) carry
# no code. Measured against 150 merged pull requests in claude-config and 60 in Overture before it
# shipped: every flag it dropped was a word in a comment, string, label, doc or fixture.
#
# SHELL STRINGS (claude-config#1540). A quoted shell string is a PROGRAM when the command it belongs
# to runs one (awk, sed, jq, a shell, python, node, perl, ruby, eval, trap, ssh, watch): its text
# stays code. Handed to any other command (a test helper, printf, echo, grep) it is data, which is
# what the #1477 suite fixtures were. A single quote left open at the end of a line keeps its text as
# code, because it usually closes a program opened above the hunk and what follows is the code that
# runs it. What this reads as data although it runs: a script written out by printf or an escaped
# heredoc and run later, and a command string piped into a shell or run through a variable.
#
# Sourced by the shell callers; run as `bash failure-handling.sh files < diff` by the rest, which
# prints each file whose added code handles failure, one per line, in diff order.

# Its own folder by parameter expansion, never dirname, which a caller's PATH may lack (#1104).
FH_LIB_DIR="${BASH_SOURCE[0]%/*}"; [ "$FH_LIB_DIR" != "${BASH_SOURCE[0]}" ] || FH_LIB_DIR=.; FH_LIB_DIR="$(cd "${FH_LIB_DIR:-/}" && pwd)"
# shellcheck source=lib/source-class.sh
declare -F is_test >/dev/null 2>&1 || . "$FH_LIB_DIR/source-class.sh"

# The language family a path is read as. prose has no code; shell keeps $expansions inside double
# quotes as code (a $(...) one read as a command of its own, so its strings are data unless a runner
# takes them), and a string handed to a program runner, as code (SHELL STRINGS above); hash languages comment with #;
# slash languages with // and /* */; sql with --.
fh_lang() {   # $1 = path
  fh__lang_set "$1"
  printf '%s\n' "$FH__LANG"
}
# The same answer left in FH__LANG, so a caller reading it for every file starts no subshell.
fh__lang_set() {   # $1 = path
  local base="${1##*/}"
  case "$base" in
    *.md|*.markdown|*.txt|*.rst|*.adoc) FH__LANG=prose ;;
    *.sh|*.bash|*.zsh) FH__LANG=shell ;;
    *.py|*.pyi) FH__LANG=python ;;
    *.rb|*.rake) FH__LANG=ruby ;;
    *.yml|*.yaml|*.toml|*.pl|*.r|*.R|*.mk|*.cfg|*.conf|*.ini|Makefile|Dockerfile) FH__LANG=hash ;;
    *.sql) FH__LANG=sql ;;
    *.*) FH__LANG=slash ;;
    *) FH__LANG=shell ;;   # no extension: a script here is a shell script (claude-sync, the bin/ tools)
  esac
}

# The commands that RUN a program handed to them as a string (SHELL STRINGS above), as one awk
# alternation, named once: the awk below reads it, and so does the lessons advisory, which asks the
# same question of the command a heredoc is handed to (claude-config#3071). No backslash in it, so it
# travels through awk -v unchanged.
FH_RUNNER_WORDS='awk|gawk|mawk|nawk|sed|jq|perl|ruby|node|deno|bun|python[0-9.]*|bash|sh|zsh|dash|ksh|fish|pwsh|osascript|eval|trap|ssh|watch'

# The same question for Python, JavaScript, TypeScript and Swift, asked of a line's CODE text (strings and
# comments gone): a call that RUNS a string it is handed. As a command: child_process's exec and
# spawn, subprocess, os.system, popen, and a Swift Process given its arguments or started with
# Process.run. As SQL: a client method called execute, executemany, executescript, query, prepare
# (better-sqlite3's db.prepare(...).run()), unsafe, raw, rpc or exec_driver_sql (SQLAlchemy); sql on
# a receiver whose name starts lower case, or on a call's result (pyspark's spark.sql, DuckDB's
# con.sql, getOrCreate().sql), never on a type or an implicit member, since Overture's Swift tests
# throw Failure.sql("open failed"); Prisma's $executeRaw, $executeRawUnsafe, $queryRaw and
# $queryRawUnsafe, called or used as a tagged template; a tagged sql template; and SQLite's C calls
# sqlite3_exec and sqlite3_prepare. The lessons advisory reads a test file's string as code only on
# a line holding one (claude-config#3083; Swift's, #3104; prepare, the lessons review of #3104;
# Prisma, sql and exec_driver_sql, #3122). Prisma's dollar sign is written [$], a literal in a
# bracket, and a dot must come before it, so a name like fake$executeRaw( is not Prisma. Prisma's
# $queryRaw is here beside $executeRaw because a DELETE ... RETURNING is run through it. Bare run(
# and call( are left out on purpose: they are what a suite names its own helpers, and of the 150
# added lines measured for #3083 on 2026-11-16 they were the commonest call a fixture string was
# handed to. No backslash in it, so it travels through the environment into awk unchanged. The
# arguments match is an assignment only: a == or === comparison is a test asserting, and runs
# nothing.
FH_RUNNER_CALLS='(^|[^A-Za-z0-9_$])(exec|execSync|execFile|execFileSync|spawn|spawnSync|system|popen|Popen|check_call|check_output|getoutput|getstatusoutput)[[:space:]]*[(]|subprocess[.](run|call)[[:space:]]*[(]|[.](execute|executemany|executescript|query|prepare|unsafe|raw|rpc|exec_driver_sql)[[:space:]]*[(]|(^|[^A-Za-z0-9_$])[a-z_][A-Za-z0-9_]*[.]sql[[:space:]]*[(]|[)][.]sql[[:space:]]*[(]|[.][$](executeRaw|queryRaw)(Unsafe)?[[:space:]]*[(`]|(^|[^A-Za-z0-9_$])(sql|SQL)[[:space:]]*[`]|sqlite3_(exec|prepare[_a-z0-9]*)[[:space:]]*[(]|Process[.](run|launchedProcess)[[:space:]]*[(]|[.]arguments[[:space:]]*=([^=]|$)'

# The awk that does the work. `want` is code (print the normalized lines), catch, retry or any (exit
# 0 when the construct is present, 1 when not). One pass, so a large pushed file costs one read.
FH_AWK='
# LINEAR IN A LONG LINE (claude-config#2249). macOS awk prices substr(s, i, 1) by the length of the
# whole of s, and copies a string whole on every append, so a scan that read each character with
# substr and built its code text as out = out c was quadratic in the length of one line: a settled
# design page holds its frames as one line of JSON, and at 1.6 MB that line took 99 s (measured
# 2026-11-04), long enough
# for the push gate to be killed before it judged anything. So each line is split ONCE into its
# characters, C[1..NC], and the code text is kept as an array of characters, O[1..OLEN], joined once
# when the line is done. The answers are the old ones: the two were compared over a corpus of real
# diffs before this shipped, and test-failure-handling.sh times a long line against short ones.
function emit1(c) {
  O[++OLEN] = c
  if (lang != "shell") return
  # What runs_program needs, kept as the text arrives: whether a word since the last | ; & ( or
  # backtick names a program runner (RUNS), and where the word being written began (WS).
  if (index("|;&(`", c)) { RUNS = 0; WS = OLEN + 1 }
  else if (c == " " || c == "\t") { if (WS < OLEN && runner_word(join(O, WS, OLEN - 1))) RUNS = 1; WS = OLEN + 1 }
}
function emitn(x,   E, m, k) { m = split(x, E, ""); for (k = 1; k <= m; k++) emit1(E[k]) }
function emit_span(i, k,   j) { for (j = i; j <= k && j <= NC; j++) emit1(C[j]) }
function reset_out() { OLEN = 0; RUNS = 0; WS = 1 }
function join(A, lo, hi,   B, m, j, k, t) {
  # Short pieces first, then pairs of pieces, so no string is copied more than log2 times.
  if (hi < lo) return ""
  m = 0
  for (j = lo; j <= hi; j += 256) { t = ""; for (k = j; k <= hi && k < j + 256; k++) t = t A[k]; B[++m] = t }
  while (m > 1) { k = 0; for (j = 1; j <= m; j += 2) { t = (j < m) ? B[j] B[j + 1] : B[j]; B[++k] = t }; m = k }
  return B[1]
}
function keep_expansion(i,   c, d, j) {
  # A shell $expansion inside double quotes is code, copied whole: $name, ${...}, $((...)). A $(...)
  # never reaches here: normalize reads it as a command of its own (claude-config#3071).
  c = C[i + 1]
  if (c == "(") {
    d = 0
    for (j = i + 1; j <= NC; j++) {
      c = C[j]
      if (c == "(") d++
      else if (c == ")") { d--; if (d == 0) break }
    }
    return j
  }
  if (c == "{") { for (j = i + 2; j <= NC; j++) if (C[j] == "}") return j; return NC }
  for (j = i + 1; j <= NC && C[j] ~ /[A-Za-z0-9_]/; j++) ;
  return j - 1
}
function template_expr_end(i,   d, j, c) {
  # The ${...} of a template literal is code, and may hold another template with its own ${...}, so
  # it ends at the brace that balances its opening one, never at the first } (9ed36c578 lost five
  # real catches to that misread).
  d = 0
  for (j = i + 1; j <= NC; j++) {
    c = C[j]
    if (c == "{") d++
    else if (c == "}") { d--; if (d == 0) return j }
  }
  return NC
}
function closes_unseen(s, i,   before, after) {
  # A triple quote met outside any string, on lines that may begin INSIDE a string opened above the
  # hunk: is it the CLOSE of that string? Yes when it stands alone on its line, or follows text that
  # cannot open a string (an opener follows = ( [ { , : + % or return, yield, or, and, else, in, is,
  # not, lambda, or a prefix such as r f b). Read as an opening instead, it swallowed the code after
  # it (ef1291176 lost a real except that way).
  before = substr(s, 1, i - 1); after = substr(s, i + 3)
  sub(/[ \t]+$/, "", before); sub(/^[ \t]+/, "", before); sub(/[ \t]+$/, "", after)
  if (before == "") return (after == "")
  if (before ~ /[=(\[{,:+%]$/) return 0
  if (before ~ /(^|[^A-Za-z0-9_])(return|yield|or|and|else|in|is|not|lambda|print)$/) return 0
  if (before ~ /(^|[^A-Za-z0-9_])[rRbBfFuU]{1,2}$/) return 0
  return 1
}
function normalize(s,   i, c, nx, k, t3) {
  NC = split(s, C, ""); reset_out(); i = 1; SD = 0; ansic = 0
  # A slash language line that is the middle of a block comment opened above the hunk.
  if (lang == "slash" && !block && triple == "" && !tmpl && s ~ /^[ \t]*\*([ \t\/]|$)/) {
    k = index(s, "*/")
    if (!k) return ""
    i = k + 2
  }
  while (i <= NC) {
    c = C[i]; nx = c C[i + 1]
    if (block) { if (nx == "*/") { block = 0; i += 2 } else i++; continue }
    if (triple != "") {
      if (nx C[i + 2] == triple) { if (qn) emit1("S"); emitn(triple); triple = ""; i += 3 } else { qn++; i++ }
      continue
    }
    if (tmpl) {
      if (c == "\\") { qn++; i += 2; continue }
      if (c == "`") { if (qn) emit1("S"); emit1("`"); tmpl = 0; i++; continue }
      if (nx == "${") { k = template_expr_end(i); emit_span(i, k); i = k + 1; continue }
      qn++; i++; continue
    }
    if (q != "") {
      if (qcode) {
        # A program handed to a command that runs it: its text is code, copied as it stands.
        if ((q == "\"" || ansic) && c == "\\") { emit_span(i, i + 1); i += 2; continue }
        if (c == q) { emit1(q); q = ""; qcode = 0; ansic = 0; i++; continue }
        emit1(c); i++; continue
      }
      # Inside shell single quotes a backslash is an ordinary character, never an escape, except in
      # an ANSI C string (a dollar sign before the single quote), where a backslash escapes the quote
      # (claude-config#3071). No single quote may be written here: this program is a shell string.
      if (c == "\\" && !(lang == "shell" && q == "\x27" && !ansic)) { qn++; i += 2; continue }
      if (c == q) { if (qn) emit1("S"); emit1(q); q = ""; ansic = 0; i++; continue }
      # A command substitution inside double quotes is a command of its own (claude-config#3071):
      # its words are code and its strings are judged as at the top level, so a fixture handed to
      # printf there is data. Copied whole, as it was, the fixture read as code. The double quote it
      # sits in is put back at the ) that closes it. An arithmetic $(( )) is still copied whole.
      if (lang == "shell" && q == "\"" && c == "$" && C[i + 1] == "(" && C[i + 2] != "(") {
        SD++; SQN[SD] = qn; SP[SD] = 1; q = ""; emit1("$"); emit1("("); i += 2; continue
      }
      if (lang == "shell" && q == "\"" && (c == "$") && C[i + 1] ~ /[A-Za-z_({]/) {
        k = keep_expansion(i); emit_span(i, k); i = k + 1; continue
      }
      qn++; i++; continue
    }
    # Outside any string or comment.
    if (SD) {
      # Inside a command substitution opened within double quotes: its closing ) returns to them.
      if (c == "(") SP[SD]++
      else if (c == ")" && --SP[SD] == 0) { emit1(")"); q = "\""; qn = SQN[SD]; SD--; i++; continue }
    }
    if (lang == "slash" && nx == "//") break
    if (lang == "slash" && nx == "/*") { block = 1; i += 2; continue }
    # The close of a block comment opened above the hunk: what came before it was comment.
    if ((lang == "slash" || lang == "sql") && nx == "*/") { reset_out(); i += 2; continue }
    if (lang == "sql" && nx == "--") break
    if (lang == "sql" && nx == "/*") { block = 1; i += 2; continue }
    if ((lang == "shell" || lang == "python" || lang == "ruby" || lang == "hash") && c == "#") {
      if (lang != "shell") break
      # In shell a # opens a comment only at the start of a word, never in $# or ${#x}.
      if (i == 1 || C[i - 1] ~ /[ \t;&|(]/) break
    }
    t3 = nx C[i + 2]
    if ((lang == "python" || lang == "slash") && (t3 == "\"\"\"" || t3 == "\x27\x27\x27")) {
      if (closes_unseen(s, i)) { reset_out(); i += 3; continue }
      triple = t3; emitn(triple); qn = 0; i += 3; continue
    }
    if (lang == "slash" && c == "`") { tmpl = 1; qn = 0; emit1(c); i++; continue }
    if (c == "\"" || c == "\x27") {
      # In shell, a quoted string handed to a command that runs it (awk, a shell, python -c, trap,
      # eval) is a program, so its text stays code; handed to any other command it is data.
      ansic = (lang == "shell" && c == "\x27" && i > 1 && C[i - 1] == "$")
      q = c; qn = 0; qcode = (lang == "shell" && runs_program()); emit1(c); qi = i; qo = OLEN; i++; continue
    }
    emit1(c); i++
  }
  # A shell single quote still open at the end of the line most often CLOSES a program opened above
  # the hunk (an awk program whose last line reads: quote, "$f" || exit 1), so what follows it is the code that runs it, kept as
  # it stands; when it opens one instead, the text after it is the first line of that program.
  if (lang == "shell" && q == "\x27" && !qcode) { q = ""; qcode = 0; return join(O, 1, qo) substr(s, qi + 1) }
  if (q != "" && qn) emit1("S")
  q = ""; qcode = 0; ansic = 0; SD = 0   # an ordinary string never runs past its line
  return join(O, 1, OLEN)
}
function runs_program() {
  # The simple command a quote belongs to is the text after the last | ; & ( or backtick; it runs a
  # program when any of its words, read without a leading path, names something that runs one. The
  # finished words were read as they were written (emit1); only the word in progress is read here.
  return RUNS || (WS <= OLEN && runner_word(join(O, WS, OLEN)))
}
function runner_word(w) {
  sub(/^.*\//, "", w)
  return (w ~ ("^(" runners ")$"))
}
function is_retry_token(t) { return tolower(t) ~ /retr(y|ies|ied|ying)/ }
function is_attempt_token(t) {
  return t ~ /^([Aa]ttempts?|[Tt]ries)$/ || tolower(t) ~ /_(attempts?|tries)$/ || t ~ /[a-z0-9](Attempts?|Tries)$/
}
function has_retry(code, low,   rest, t, after, loop, attempts, P, np, k) {
  if (low ~ /backoff|exponential|maxattempts/) return 1
  if (low ~ /(^|[^a-z0-9_])2[ \t]*\*\*[ \t]*[a-z_$(]/ || low ~ /pow\([ \t]*2[ \t]*,/ || low ~ /(^|[^a-z0-9_])1[ \t]*<<[ \t]*[a-z_$(]/) return 1
  loop = (low ~ /(^|[^a-z0-9_])(for|while|until|repeat)([^a-z0-9_]|$)/)
  attempts = 0
  # Every identifier in one pass: each is wrapped in a \001 byte, so split leaves the text before the
  # first in P[1], the identifiers at the even indexes and the text between them at the odd ones. The
  # old scan copied the rest of the line after every identifier, quadratic in a long line (#2249).
  if (!index(code, "\001")) {
    t = code
    gsub(/[A-Za-z_][A-Za-z0-9_]*/, "\001&\001", t)
    np = split(t, P, "\001")
    for (k = 2; k <= np; k += 2) {
      if (is_attempt_token(P[k])) attempts = 1
      if (!is_retry_token(P[k])) continue
      if (testfile) {
        # The fixture value and what ends it sit in the next three pieces; the fourth, an identifier,
        # is added when there is one so that $ cannot match before it.
        after = P[k + 1] P[k + 2] P[k + 3]
        if (k + 4 <= np) after = after P[k + 4]
        if (after ~ /^[ \t]*:[ \t]*(-?[0-9][0-9.]*|true|false|null|nil|none|None|undefined|"S?"|\x27S?\x27)[ \t]*([,}\]]|$)/) continue
      }
      return 1
    }
    return (loop && attempts)
  }
  # A line holding a \001 byte of its own is read by the old scan, so the split cannot misplace it.
  rest = code
  while (match(rest, /[A-Za-z_][A-Za-z0-9_]*/)) {
    t = substr(rest, RSTART, RLENGTH)
    after = substr(rest, RSTART + RLENGTH)
    rest = after
    if (is_attempt_token(t)) attempts = 1
    if (!is_retry_token(t)) continue
    # Fixture data in a test: a retry word used only as a key given a literal value.
    if (testfile && after ~ /^[ \t]*:[ \t]*(-?[0-9][0-9.]*|true|false|null|nil|none|None|undefined|"S?"|\x27S?\x27)[ \t]*([,}\]]|$)/) continue
    return 1
  }
  return (loop && attempts)
}
function has_catch(low) {
  if (low ~ /(^|[^a-z0-9_])catch[ \t]*[({]/) return 1
  if (low ~ /(^|[^a-z0-9_])catch[ \t]+(let|var|is)([^a-z0-9_]|$)/) return 1
  if (low ~ /^[ \t]*except([ \t]+[^:]*)?[ \t]*:/) return 1
  if (lang == "ruby" && low ~ /(^|[^a-z0-9_])rescue([^a-z0-9_]|$)/) return 1
  return 0
}
function has_error_branch(low) {
  if (low ~ /(^|[^a-z0-9_.])(throw|raise)([^a-z0-9_]|$)/) return 1
  if (low ~ /(^|[^a-z0-9_.])try[ \t]*[:{?!]/) return 1
  if (low ~ /err[ \t]*!=[ \t]*nil/) return 1
  if (low ~ /(^|[^a-z0-9_])if[ \t]*\([ \t]*!?[ \t]*(err|error)[ \t]*\)/) return 1
  if (low ~ /\.ok([^a-z0-9_(]|$)/) return 1
  if (low ~ /(status|statuscode|status_code|returncode|exitcode|exit_code|exitstatus)[ \t]*(===?|!==?|>=?|<=?)/) return 1
  if (low ~ /(^|[^a-z0-9_])on_?error([^a-z0-9_]|$)/) return 1
  if (lang == "shell") {
    if (low ~ /\|\|[ \t]*(\{|exit|return|die|fail|bail)/) return 1
    if (low ~ /(^|[^a-z0-9_])(if|elif|while|until)[ \t]+![ \t]/) return 1
    if (low ~ /\$\?/) return 1
    if (low ~ /(^|[^a-z0-9_])trap[ \t]/) return 1
  }
  return 0
}
BEGIN { block = 0; triple = ""; tmpl = 0; q = ""; qcode = 0; found = 0 }
{
  if (lang == "prose") next
  code = normalize($0)
  if (want == "code") { print code; next }
  low = tolower(code)
  if ((want == "catch" || want == "any") && has_catch(low)) { found = 1; exit }
  if ((want == "retry" || want == "any") && has_retry(code, low)) { found = 1; exit }
  if (want == "any" && has_error_branch(low)) { found = 1; exit }
}
END { if (want != "code") exit !found }
'

# Every awk over the pushed text runs in the C locale, which reads each byte as a character. The
# text is a diff no JSON reader has parsed, and under a UTF-8 locale macOS awk stops with an error at
# the first pattern that scans a byte that is not UTF-8, so every line after it went unread and the
# answer was "handles no failure" (claude-config#1900). Every pattern here is ASCII.
fh__run() {   # $1 = want  $2 = path  [$3 = a file of lines; stdin when absent]
  local lang testfile=0
  fh__lang_set "$2"; lang="$FH__LANG"
  is_test "$2" && testfile=1
  if [ -n "${3:-}" ]; then
    LC_ALL=C awk -v want="$1" -v lang="$lang" -v testfile="$testfile" -v runners="$FH_RUNNER_WORDS" "$FH_AWK" "$3"
  else
    LC_ALL=C awk -v want="$1" -v lang="$lang" -v testfile="$testfile" -v runners="$FH_RUNNER_WORDS" "$FH_AWK"
  fi
}

# The added lines on stdin, read as code: string literal contents and comments removed.
fh_code_only() {   # $1 = path
  fh__run code "$1"
}

# Each answers by its exit status: 0 when the construct is in the lines, 1 when it is not.
fh_catch() {   # $1 = path  $2 = a file holding the added lines
  fh__run catch "$1" "$2"
}

fh_retry() {   # $1 = path  $2 = a file holding the added lines
  fh__run retry "$1" "$2"
}

fh_handles_failure() {   # $1 = path  $2 = a file holding the added lines
  fh__run any "$1" "$2"
}

# A unified diff on stdin; prints each file whose ADDED lines handle failure, in diff order.
#
# One awk pass splits the added lines into a file per path, so the diff is read once whatever the
# number of paths: a push gate calls this inside a fixed time limit (claude-config#4969).
#
# FH_STOP, when set, names a function asked before each path is read: when it answers 0 the reading
# stops, what was found so far is printed, and the status is 3, so a caller with a deadline can stop
# in time and say so rather than be killed at its limit.
fh_files() {
  local tmp f i=0
  # The C locale for every tool below, as for awk elsewhere here: under a UTF-8 locale macOS awk
  # stops at the first byte that is not UTF-8 (claude-config#1900).
  local -x LC_ALL=C
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/claude-failure-handling.XXXXXXXX")" || return 1
  # names: each path with added lines, once, in the order the diff first gives it; <n>: the added
  # lines of the nth path, in diff order, appended so a path the diff gives twice keeps both.
  LC_ALL=C awk -v dir="$tmp" '
    # git ends the +++ line of a path holding a space with a tab, which is not part of the name: the
    # name is what stands before the first tab (a path holding a tab itself git writes quoted).
    /^\+\+\+ / { f = substr($0, 5); sub(/\t.*$/, "", f); sub(/^b\//, "", f); if (f == "/dev/null") f = ""; next }
    /^diff --git / { f = ""; next }
    # The lessons review appends whole files AFTER its diff (lib/ai-review-common.sh), so the first
    # such header ends the diff. Their text is not added lines, even a line beginning with + or a
    # diff header quoted inside a test file, so nothing past it is read.
    /^===== FULL FILE / { exit }
    /^\+/ {
      if (f == "") next
      if (!(f in idx)) { idx[f] = ++n; print f > (dir "/names") }
      out = dir "/" idx[f]
      if (out != open) { if (open != "") close(open); open = out }
      print substr($0, 2) >> out
    }
  '
  [ -f "$tmp/names" ] || { rm -rf "$tmp"; return 0; }
  while IFS= read -r f; do
    i=$((i + 1))
    if [ -n "${FH_STOP:-}" ] && "$FH_STOP"; then
      rm -rf "$tmp"
      return 3
    fi
    fh_handles_failure "$f" "$tmp/$i" && printf '%s\n' "$f"
  done < "$tmp/names"
  rm -rf "$tmp"
  return 0
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    files) fh_files ;;
    *) echo "usage: bash failure-handling.sh files < unified-diff" >&2; exit 2 ;;
  esac
fi
