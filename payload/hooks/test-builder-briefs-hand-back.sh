#!/usr/bin/env bash
# A whole tree scan: a send touching these paths runs this suite (claude-config#809).
# send-gate: scans CLAUDE.md skills/ agents/ commands/ mods/job-watcher/hooks/jobs.ts
# Text read by a dispatched agent never tells it to merge its own pull request (claude-config#2344).
#
# On 2026-11-05 a builder brief that asked the agent to merge its own green pull request, as the
# global rules then said ("finish the merge yourself"), was refused WHOLE by the auto mode classifier
# with "[Merge Without Review]", and the green work waited overnight. The decision recorded on #2344:
# builders never merge. A dispatched agent hands back an open green PR, or a pushed branch and a PR
# body, and the main session merges it with merge-when-ready.sh. Letting auto mode allow agent merges
# was not built, because it loosens a security control.
#
# So this holds every text a brief is built from, or that an agent reads directly, to that decision:
#   A. in the global rules, every skill, agent and command, and the job watcher's refusal to a
#      subagent: no "finish the merge" and no un-negated "merge its/your/their own pull request";
#   B. in the files an agent reads as its own instructions (agents/*.md, the orchestrate agent
#      rules): no merge-when-ready, no gh pr merge, and no "merge the PR / merge it", on any line
#      that does not say never or not.
# "Merge the green PR yourself" in the global rules stays: it is addressed to the main session, and
# rule A is calibrated (2026-11-06) to pass it while failing the old builder wording.
# Each rule is first seen to fail on fixtures carrying the old wording (L1), then run on the payload.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PAYLOAD="${BUILDER_BRIEFS_PAYLOAD:-$(cd "$DIR/.." && pwd)}"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}

# Rule A, over any file: prints file:line for each line telling the reader to merge its own PR.
rule_a() {
  perl -ne '
    my $l = lc $_;
    if ($l =~ /\bfinish(?:es|ing)? (?:the|its|your) merge\b/
        || $l =~ /(?<!never )(?<!not )(?<!n.t )\bmerges? (?:its|your|their) own (?:pull requests?|prs?)\b/) {
      print "$ARGV:$.\n";
    }
    close ARGV if eof;
  ' "$@"
}

# Rule B, over files an agent reads as its own instructions: any merge step on an un-negated line.
rule_b() {
  perl -ne '
    my $l = lc $_;
    if ($l !~ /\b(?:never|not|don.t|no)\b/
        && ($l =~ /merge-when-ready/ || $l =~ /\bgh pr merge\b/
            || $l =~ /\bmerge (?:it|your (?:own )?(?:pr|pull request)|the (?:green )?(?:pr|pull request))\b/)) {
      print "$ARGV:$.\n";
    }
    close ARGV if eof;
  ' "$@"
}

FIX="$(mktemp -d "${TMPDIR:-/tmp}/builder-briefs.XXXXXX")"
trap 'rm -rf "$FIX"' EXIT

# ---- the rules fail on the old wording (L1) ----
# The global rules' sentence before #2344, verbatim.
printf '%s\n' '- **A dispatched agent hands back.** Tell every agent you dispatch: wait for a check watcher, Monitor, merge helper or test run in the foreground, or stop it with TaskStop, and then either finish the merge yourself or hand back your report for the main session to merge.' > "$FIX/old-rules.md"
# The job watcher's refusal to a subagent before #2344, verbatim.
printf '%s\n' "  'Either wait for it in the foreground, finish what it was for, or stop it with TaskStop; then hand back your report, or finish the merge yourself.'" > "$FIX/old-jobs.ts"
printf '%s\n' 'Once CI is green, merge your own pull request.' > "$FIX/own.md"
printf '%s\n' '- Merge with `bash ~/.claude/hooks/lib/merge-when-ready.sh <n> --delete-branch` once checks pass.' > "$FIX/helper.md"
printf '%s\n' '- When checks are green run `gh pr merge 12 --squash`.' > "$FIX/ghmerge.md"
printf '%s\n' '- Open the PR and merge it once CI is green.' > "$FIX/mergeit.md"

for f in old-rules.md old-jobs.ts own.md; do
  check "rule A fires on $f" "$([ -n "$(rule_a "$FIX/$f")" ] && echo ok || echo "rule A passed text telling an agent to merge")"
done
for f in helper.md ghmerge.md mergeit.md; do
  check "rule B fires on $f" "$([ -n "$(rule_b "$FIX/$f")" ] && echo ok || echo "rule B passed a brief naming a merge step")"
done

# ---- and pass the wording that agrees with the classifier ----
printf '%s\n' '- **Keep the issue loop moving:** Merge the green PR yourself (verify with `gh`).' > "$FIX/main.md"
printf '%s\n' 'This session merges. It never works an item itself, and agents never merge their own pull requests.' > "$FIX/never.md"
printf '%s\n' '- A dispatched agent never merges its own pull request; it hands back for the main session to merge.' > "$FIX/never2.md"
printf '%s\n' '- Push your branch. Do not open or merge a pull request.' > "$FIX/donot.md"
printf '%s\n' '- Never run `merge-when-ready.sh` or `gh pr merge` yourself; the main session merges.' > "$FIX/nevertool.md"
for f in main.md never.md never2.md donot.md nevertool.md; do
  check "rule A passes $f" "$([ -z "$(rule_a "$FIX/$f")" ] && echo ok || echo "rule A fired on wording that agrees")"
done
for f in never.md donot.md nevertool.md; do
  check "rule B passes $f" "$([ -z "$(rule_b "$FIX/$f")" ] && echo ok || echo "rule B fired on wording that agrees")"
done

# ---- the payload ----
if [ ! -f "$PAYLOAD/CLAUDE.md" ] || [ ! -d "$PAYLOAD/skills" ]; then
  printf 'SUITE-NOT-RUN %s\n' "no payload with CLAUDE.md and skills/ at $PAYLOAD"
  exit 2
fi
# Each listing read into a variable first, then fed from a here document (a process substitution is
# a child the shell never waits for, #2040), skipping the one empty line an empty listing gives.
# Only what the sync carries (claude-config#2750): installed, the payload is ~/.claude, whose skills/
# also holds Claude Code's .trash and the Claude app's downloads, and lib/synced-trees.sh is the one
# list of what a scan of the config may read.
. "$DIR/lib/synced-trees.sh" && declare -F synced_files >/dev/null || {
  echo "FAIL: $(basename "$0"): lib/synced-trees.sh is missing or holds no synced_files, so the scan cannot tell a skill the sync carries from a copy a Mac keeps for itself."
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$((fail + 1))"
  exit 1
}
brief_texts(){ # brief_texts <payload> -> the global rules, then every skill, agent and command .md the sync carries
  local listed
  printf '%s\n' "$1/CLAUDE.md"
  listed="$(synced_files "$1" skills agents commands)" || return 1
  printf '%s\n' "$listed" | grep '\.md$'
}
a_list="$(brief_texts "$PAYLOAD")"
b_list="$(synced_files "$PAYLOAD" agents | grep '\.md$')"
a_files=()
while IFS= read -r f; do [ -n "$f" ] && a_files+=("$f"); done <<< "$a_list"
[ -f "$PAYLOAD/mods/job-watcher/hooks/jobs.ts" ] && a_files+=("$PAYLOAD/mods/job-watcher/hooks/jobs.ts")
b_files=()
while IFS= read -r f; do [ -n "$f" ] && b_files+=("$f"); done <<< "$b_list"
[ -f "$PAYLOAD/skills/orchestrate/agent-rules.md" ] && b_files+=("$PAYLOAD/skills/orchestrate/agent-rules.md")

# A scan that read nothing would pass (L98), so it must have read the files it exists for.
check "rule A reads the global rules, the skills and the job watcher refusal" \
  "$([ "${#a_files[@]}" -gt 50 ] && [ -f "$PAYLOAD/mods/job-watcher/hooks/jobs.ts" ] && echo ok || echo "only ${#a_files[@]} files found under $PAYLOAD")"
check "rule B reads the orchestrate agent rules" \
  "$([ -f "$PAYLOAD/skills/orchestrate/agent-rules.md" ] && [ "${#b_files[@]}" -gt 1 ] && echo ok || echo "only ${#b_files[@]} agent instruction files found")"

hits="$(rule_a "${a_files[@]}")"
check "no text tells a dispatched agent to merge its own pull request" "$([ -z "$hits" ] && echo ok || echo "$hits")"
hits="$(rule_b "${b_files[@]}")"
check "no agent instruction file names a merge step" "$([ -z "$hits" ] && echo ok || echo "$hits")"

# ---- C. the files a brief names for an agent's detail are ones Claude Code lets it write (#2671) ----
# On 2026-11-10 three read only agents on the work MacBook were refused writing `findings.md` in
# their working folder with "Subagents should return findings as text, not write report files", and
# each put its whole evidence into its report instead, the long report the 300 word rule exists to
# prevent. The refusal is Claude Code's own Write tool (2.1.322): any call from a subagent whose file
# name matches the pattern below is refused, whatever it holds (measured from a subagent the same
# day: findings.md and Summary-2.md refused; my-findings.md, findings.txt and evidence.md written).
# REFUSED_MD is the pattern's source, its one home in this repository. A bundle up to 2.1.337 holds
# it as the literal /SOURCE/i; 2.1.339 holds every regex as its bare source with the flags stored
# apart, so the source is what both carry, and the i flag is not readable there (#4655).
REFUSED_MD='^(REPORT|SUMMARY|FINDINGS|ANALYSIS).*\.md$'
# Rule C, over any file: prints file:line:name for each .md file name, standing after a backtick, a
# slash, a quote or white space, that the pattern refuses.
rule_c() {
  perl -ne '
    while (/(?:^|[\s`\x27"\/(])((?:report|summary|findings|analysis)[\w.-]*\.md)(?![\w.-])/gi) {
      print "$ARGV:$.:$1\n";
    }
    close ARGV if eof;
  ' "$@"
}
printf '%s\n' '- Write your evidence to `<working folder>/findings.md` and hand back 300 words.' > "$FIX/findings.md.txt"
printf '%s\n' 'Put the detail in REPORT-final.md and the summary in summary.md.' > "$FIX/report.md.txt"
printf '%s\n' '- the full test output in `tests.txt`, the evidence in `evidence.md`, notes in `my-findings.md`.' > "$FIX/allowed.md.txt"
for f in findings.md.txt report.md.txt; do
  check "rule C fires on $f" "$([ -n "$(rule_c "$FIX/$f")" ] && echo ok || echo "rule C passed a file name Claude Code refuses a subagent")"
done
check "rule C passes allowed.md.txt" "$([ -z "$(rule_c "$FIX/allowed.md.txt")" ] && echo ok || echo "rule C fired on $(rule_c "$FIX/allowed.md.txt")")"

# Installed, the payload is ~/.claude, which also holds what a Mac keeps for itself: Claude Code's
# skills/.trash, the Claude app's skills/synced, and copies of skills an agent kept in its session
# notes. On 2026-11-11 rule C failed the pull on a trashed deep-research skill naming report-writer.md
# (claude-config#2750). The scan reads what lib/synced-trees.sh lists, so a refused name in any of
# those is ignored while the same name in a real skill still fails.
FP="$FIX/installed"
for d in skills/.trash/1791847280260-1-Ab/deep-research skills/synced/acct/skill-creator \
  state/session-notes/p/s/2721/base/skills/deep-research skills/clean; do
  mkdir -p "$FP/$d"
done
printf '%s\n' 'Write your evidence to `findings.md`.' > "$FP/skills/.trash/1791847280260-1-Ab/deep-research/SKILL.md"
printf '%s\n' 'Write your evidence to `findings.md`.' > "$FP/skills/synced/acct/skill-creator/SKILL.md"
printf '%s\n' 'Write your evidence to `findings.md`.' > "$FP/state/session-notes/p/s/2721/base/skills/deep-research/SKILL.md"
printf '%s\n' 'Write your evidence to `evidence.md`.' > "$FP/skills/clean/SKILL.md"
: > "$FP/CLAUDE.md"
fix_list="$(brief_texts "$FP")"
check "#2750 the scan of that tree reads the global rules and the real skill" \
  "$(grep -qx "$FP/CLAUDE.md" <<< "$fix_list" && grep -qx "$FP/skills/clean/SKILL.md" <<< "$fix_list" && echo ok || echo "listed: $fix_list")"
fix_hits="$(rule_c $(brief_texts "$FP"))"
check "#2750 rule C ignores a refused name kept in skills/.trash, skills/synced or state/" \
  "$([ -z "$fix_hits" ] && echo ok || echo "fired on $fix_hits")"
mkdir -p "$FP/skills/real"
printf '%s\n' 'Write your evidence to `findings.md`.' > "$FP/skills/real/SKILL.md"
fix_hits="$(rule_c $(brief_texts "$FP"))"
check "#2750 rule C still fires on a refused name in a real skill" \
  "$([ "$fix_hits" = "$FP/skills/real/SKILL.md:1:findings.md" ] && echo ok || echo "reported: ${fix_hits:-nothing}")"

hits="$(rule_c "${a_files[@]}")"
check "no brief text names a file Claude Code refuses a subagent" "$([ -z "$hits" ] && echo ok || echo "$hits")"

# Both places that tell an agent where its detail goes name the files to use and the refusal, in one
# wording, so an orchestrator writing a brief by hand does not reach for findings.md again.
REFUSAL_WORDING='a `.md` file whose name starts with findings, report, summary or analysis'
# The builds the refusal was measured on. The wording names the last, so moving it moves the wording.
REFUSAL_FIRST_MEASURED=2.1.322
REFUSAL_LAST_MEASURED=2.1.346
REFUSAL_BUILDS_WORDING="Claude Code up to $REFUSAL_LAST_MEASURED refuses that name"
for f in "$PAYLOAD/CLAUDE.md" "$PAYLOAD/skills/orchestrate/agent-rules.md"; do
  check "$(basename "$f") names the refused file names in the shared wording" \
    "$(grep -F -q -- "$REFUSAL_WORDING" "$f" && echo ok || echo "missing: $REFUSAL_WORDING")"
  check "#5157 $(basename "$f") says which builds refuse the names" \
    "$(grep -F -q -- "$REFUSAL_BUILDS_WORDING" "$f" && echo ok || echo "missing: $REFUSAL_BUILDS_WORDING")"
  check "$(basename "$f") names evidence.md and tests.txt for the detail" \
    "$(grep -F -q -- '`evidence.md`' "$f" && grep -F -q -- '`tests.txt`' "$f" && echo ok || echo 'missing `evidence.md` or `tests.txt`')"
done

# The wording states a fact about Claude Code, so it is checked against the installed bundle (L244):
# a changed pattern fails here, and a build later than the last one measured with no refusal at all
# passes with a note, since the wording names the builds it holds for. Every failure names the build
# read. With no bundle to read (CI, another layout) it is UNMEASURED, never a pass.
# BUILDER_BRIEFS_CLAUDE_BIN points it at another file.
cc_bin="${BUILDER_BRIEFS_CLAUDE_BIN:-}"
if [ -z "$cc_bin" ] && command -v claude >/dev/null 2>&1; then
  cc_bin="$(readlink -f "$(command -v claude)" 2>/dev/null)"
fi
# The build a bundle is: its file name, where the installed layout keeps each build
# (versions/<build>), else the first word `--version` answers, else unknown.
bundle_build() { # bundle_build <bundle>
  local b; b="$(basename "$1")"
  if [[ "$b" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then echo "$b"; return; fi
  if [ -x "$1" ]; then
    b="$("$1" --version 2>/dev/null | awk 'NR == 1 { print $1 }')"
    if [[ "$b" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then echo "$b"; return; fi
  fi
  echo unknown
}
build_after() { # build_after <a> <b>: true when build a is later than build b
  awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, ".")
    for (i = 1; i <= 3; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 }
    exit 1 }'
}
refusal_gone_note() { # refusal_gone_note <bundle>
  echo "NOTE: Claude Code build $(bundle_build "$1") at $1 carries no subagent report file refusal, which was measured on builds $REFUSAL_FIRST_MEASURED to $REFUSAL_LAST_MEASURED (claude-config#5157): the rule about the four report names holds only for a Mac still on one of those builds"
}
# The pattern now sits in a pool of regex sources far from the refusal's event name, so each alone
# could outlive the refusal; ok needs both, or, on a build after the last one measured, neither.
check_refusal_pattern() { # check_refusal_pattern <bundle>: ok, or why the wording no longer holds
  local has_event=0 has_pattern=0 build read
  LC_ALL=C grep -a -F -q -- 'tengu_subagent_md_report_blocked' "$1" && has_event=1
  LC_ALL=C grep -a -F -q -- "$REFUSED_MD" "$1" && has_pattern=1
  build="$(bundle_build "$1")"
  read="Claude Code build $build at $1 (the refusal was last measured on build $REFUSAL_LAST_MEASURED)"
  if [ "$has_event" = 1 ] && [ "$has_pattern" = 1 ]; then echo ok
  elif [ "$has_event" = 1 ]; then
    echo "$read still refuses subagent report files but no longer with $REFUSED_MD: re-measure it and update REFUSED_MD, rule C and the wording in CLAUDE.md and agent-rules.md"
  elif [ "$has_pattern" = 1 ]; then
    echo "$read holds the pattern $REFUSED_MD but not the refusal event tengu_subagent_md_report_blocked beside it: re-measure whether it still refuses subagent report files"
  elif [ "$build" != unknown ] && build_after "$build" "$REFUSAL_LAST_MEASURED"; then echo ok
  else
    echo "$read carries neither the subagent report file refusal nor its pattern, on a build that is not later than the last one measured: re-measure what this bundle is"
  fi
}
printf '%s\n' 'if(s.agentId&&/^(REPORT|SUMMARY|FINDINGS|NOTES).*\.md$/i.test(x))l("tengu_subagent_md_report_blocked")' > "$FIX/changed-bundle.js"
check "the bundle check fails on a changed pattern" \
  "$([ "$(check_refusal_pattern "$FIX/changed-bundle.js")" != ok ] && echo ok || echo "passed a bundle whose pattern changed")"
printf '%s\n' 'if(s.agentId&&/^(REPORT|SUMMARY|FINDINGS|ANALYSIS).*\.md$/i.test(x))l("tengu_subagent_md_report_blocked")' > "$FIX/same-bundle.js"
check "the bundle check passes the pattern as measured" "$(check_refusal_pattern "$FIX/same-bundle.js")"
printf '%s\n' 'tengu_subagent_md_report_blocked is a directory' '^(?:--file|-f)$^(REPORT|SUMMARY|FINDINGS|ANALYSIS).*\.md$/__mocks__/' > "$FIX/source-pool-bundle.bin"
check "the bundle check passes the pattern held as a bare source (2.1.339 layout)" "$(check_refusal_pattern "$FIX/source-pool-bundle.bin")"
printf '%s\n' 'tengu_subagent_md_report_blocked is a directory' '^(?:--file|-f)$^(REPORT|SUMMARY|FINDINGS|NOTES).*\.md$/__mocks__/' > "$FIX/source-pool-changed.bin"
check "the bundle check fails on a changed pattern held as a bare source" \
  "$([ "$(check_refusal_pattern "$FIX/source-pool-changed.bin")" != ok ] && echo ok || echo "passed a bundle whose pattern changed")"
printf '%s\n' '^(?:--file|-f)$^(REPORT|SUMMARY|FINDINGS|ANALYSIS).*\.md$/__mocks__/' > "$FIX/pattern-without-event.bin"
check "the bundle check fails on the pattern with no refusal event beside it" \
  "$([ "$(check_refusal_pattern "$FIX/pattern-without-event.bin")" != ok ] && echo ok || echo "passed a bundle holding the pattern but no tengu_subagent_md_report_blocked")"

# 2.1.347 dropped the refusal on purpose (claude-config#5157), so a newer build carrying neither the
# event nor the pattern passes with a note. On a build up to the last one measured, or one whose
# build cannot be read, the same absence still fails. A fixture's build is its file name, as the
# installed layout keeps each build under versions/<build>.
mkdir -p "$FIX/v"
printf '%s\n' 'tengu_write_tool_not_read_hypothetical errorCode3 changed_since_read is a directory' > "$FIX/v/2.1.347"
cp "$FIX/v/2.1.347" "$FIX/v/2.1.346"
cp "$FIX/v/2.1.347" "$FIX/v/2.2.0"
cp "$FIX/v/2.1.347" "$FIX/v/cli.js"
printf '%s\n' 'tengu_subagent_md_report_blocked is a directory' '^(?:--file|-f)$^(REPORT|SUMMARY|FINDINGS|NOTES).*\.md$/__mocks__/' > "$FIX/v/2.1.348"
printf '%s\n' '^(?:--file|-f)$^(REPORT|SUMMARY|FINDINGS|ANALYSIS).*\.md$/__mocks__/' > "$FIX/v/2.1.349"
gone_347="$(check_refusal_pattern "$FIX/v/2.1.347")"
check "#5157 the bundle check passes a build after $REFUSAL_LAST_MEASURED carrying neither event nor pattern" \
  "$([ "$gone_347" = ok ] && echo ok || echo "it said: $gone_347")"
check "#5157 that pass carries a note naming the builds measured and the build read" \
  "$(note="$(refusal_gone_note "$FIX/v/2.1.347")"; [[ "$note" == *"build 2.1.347"* && "$note" == *"$REFUSAL_FIRST_MEASURED to $REFUSAL_LAST_MEASURED"* ]] && echo ok || echo "the note was: $note")"
check "#5157 the bundle check passes a newer minor build carrying neither" \
  "$([ "$(check_refusal_pattern "$FIX/v/2.2.0")" = ok ] && echo ok || echo "it failed 2.2.0")"
for f in 2.1.346 cli.js 2.1.348 2.1.349; do
  out="$(check_refusal_pattern "$FIX/v/$f")"
  check "#5157 the bundle check fails $f" "$([ "$out" != ok ] && echo ok || echo "passed $FIX/v/$f")"
  check "#5157 the failure for $f names the build read and the last build measured" \
    "$([[ "$out" == *"build $(bundle_build "$FIX/v/$f")"*"$REFUSAL_LAST_MEASURED"* ]] && echo ok || echo "it said: $out")"
done
check "#5157 a bundle whose file name is no build is read as an unknown build" \
  "$([ "$(bundle_build "$FIX/v/cli.js")" = unknown ] && echo ok || echo "read $(bundle_build "$FIX/v/cli.js")")"
check "#5157 the failure on a changed pattern names the build read" \
  "$(out="$(check_refusal_pattern "$FIX/changed-bundle.js")"; [[ "$out" == *"build unknown"*"$REFUSAL_LAST_MEASURED"* ]] && echo ok || echo "it said: $out")"

if [ -n "$cc_bin" ] && [ -f "$cc_bin" ]; then
  installed="$(check_refusal_pattern "$cc_bin")"
  check "the installed Claude Code carries the report file refusal with the pattern the rules give, or is a later build without it" "$installed"
  if [ "$installed" = ok ] && ! LC_ALL=C grep -a -F -q -- 'tengu_subagent_md_report_blocked' "$cc_bin"; then
    refusal_gone_note "$cc_bin"
  fi
else
  echo "SUITE-PART-UNMEASURED the refused file name pattern was not checked against Claude Code, because no installed bundle could be read"
fi

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
