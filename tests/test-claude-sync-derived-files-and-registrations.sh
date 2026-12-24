#!/usr/bin/env bash
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail
_suite_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$_suite_root/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$_suite_root/tests/claude-sync-suite-alone.sh" || {
  echo "FAIL: $(basename "$0"): tests/claude-sync-suite-alone.sh is missing, so this suite cannot run its checks. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
SCRIPT="$_suite_root/claude-sync"
export SCRIPT

section "== a derived file that DOES conflict is regenerated rather than handed to the operator (claude-config#282) =="
# claude-config#200 stopped the derived index from conflicting at all, by telling the clone never
# to combine it. That rule lives in .git/info/attributes, which is per clone and never travels, so
# it is absent on a clone that has not yet run a version of this tool that writes it, and it is not
# consulted by every rebase backend git has. On 2026-09-03 the conflict happened anyway: five new
# lessons here against twenty commits there, payload/LESSONS.md merged cleanly, and
# payload/LESSONS-INDEX.md was the only conflicted path, purely on its count line. The sync then
# died telling Dan to reconcile by hand, which is not something he can act on.
#
# So the failure branch recovers instead of dying, when EVERY conflicted path is a file whose
# content is a function of another file. There is nothing to reconcile about two correct renderings
# of two different inputs: the input merged, and the rendering is regenerated from it.
#
# The merge rule is turned OFF for this section, because while it works there is no conflict for
# the recovery to meet and the branch would ship having never run (L142, L535).
unset SYNC_NO_GIT
DRB="$WORK/derived-bare.git"; git init -q --bare "$DRB"
DRA="$WORK/derived-repoA"; git clone -q "$DRB" "$DRA" 2>/dev/null
DRHA="$WORK/derived-homeA"; mkdir -p "$DRHA"
echo '{"hooks":{}}' > "$DRHA/settings.json"
printf '# rules\n@LESSONS.md\n@LESSONS-INDEX.md\n' > "$DRHA/CLAUDE.md"
# Entries with long bodies. Two entries whose rule lines are nine lines apart in LESSONS.md and
# one line apart in the rendered index, so a refinement to each merges cleanly in the source and
# conflicts in the file generated from it. That is the shape the real failure had: the derived
# file is the ONLY conflicted path (claude-config#473 removed the header count that used to
# guarantee it, so the fixture has to produce the overlap itself).
python3 - "$DRHA/LESSONS.md" <<'DR_FIXTURE'
import sys
out = ["# Lessons\n"]
for sec, pairs in (("Proof over green", ((1, "one"), (2, "two"))),
                   ("Data safety", ((10, "ten"), (11, "eleven")))):
    out.append("\n## %s\n\n" % sec)
    for n, word in pairs:
        out.append("- **L%d. %s.** body %s\n" % (n, word, word))
        for k in range(8):
            out.append("  padding line %d for L%d so the hunks stay apart.\n" % (k, n))
        out.append("\n")
open(sys.argv[1], "w").write("".join(out))
DR_FIXTURE
drsync(){ # drsync <home> <repo> [extra env assignments...]
  local h="$1" r="$2"; shift 2
  env SYNC_DERIVED_MERGE_RULE=0 CLAUDE_HOME="$h" SYNC_REPO="$r" SYNC_NO_NOTIFY=1 "$@" \
    bash "$SCRIPT" sync 2>&1
}
drsync "$DRHA" "$DRA" >/dev/null 2>&1
DRRB="$WORK/derived-repoB"; git clone -q "$DRB" "$DRRB" 2>/dev/null
DRHB="$WORK/derived-homeB"; mkdir -p "$DRHB"
echo '{"hooks":{}}' > "$DRHB/settings.json"
env SYNC_DERIVED_MERGE_RULE=0 CLAUDE_HOME="$DRHB" SYNC_REPO="$DRRB" SYNC_NO_NOTIFY=1 \
  bash "$SCRIPT" pull >/dev/null 2>&1
check "#282 both Macs start from the same published lessons" \
  "grep -q 'L2. two' '$DRHB/LESSONS.md'"
# The rule really is off on this clone, or the conflict below never happens and every check here
# passes while measuring the case #200 already covers (L159).
check "#282 the seam really did leave the merge rule off" \
  "! grep -q 'merge=ours' '$DRRB/.git/info/attributes' 2>/dev/null"

# Each Mac refines a DIFFERENT entry's rule sentence, in each of the two sections. Far apart in
# LESSONS.md, so it merges cleanly; adjacent in each generated file, so BOTH of them come back
# conflicted and the only conflicted paths are derived ones. That pair is the hazard the recovery
# had to survive the split into one file per section: it used to rebuild ONE file and then stage
# every conflicted path, so a conflicted SIBLING would have been committed carrying its conflict
# markers into a file that loads into every session in every project (claude-config#473).
python3 - "$DRHA/LESSONS.md" <<'DRA_PY'
import sys
p = sys.argv[1]
t = open(p).read()
t = t.replace("- **L1. one.**", "- **L1. one, refined on Mac A.**")
t = t.replace("- **L10. ten.**", "- **L10. ten, refined on Mac A.**")
open(p, "w").write(t)
DRA_PY
drsync "$DRHA" "$DRA" >/dev/null 2>&1
python3 - "$DRHB/LESSONS.md" <<'DRB_PY'
import sys
p = sys.argv[1]
t = open(p).read()
t = t.replace("- **L2. two.**", "- **L2. two, refined on Mac B.**")
t = t.replace("- **L11. eleven.**", "- **L11. eleven, refined on Mac B.**")
open(p, "w").write(t)
DRB_PY
out_dr="$(drsync "$DRHB" "$DRRB")"; dr_rc=$?
dbg "#282 two sided sync with the merge rule off said: $out_dr"
check "#282 the sync completes rather than dying on the derived index" "[ '$dr_rc' -eq 0 ]"
check "#282 and it does not tell Dan to reconcile by hand" \
  "! grep -q \"reconcile by hand\" <<< \"\$out_dr\""
# The positive control: the lessons really did come together, so the checks above are about the
# recovery rather than about a sync that quietly did nothing (L159, L100).
check "#282 the merged lessons carry both Macs' refinements" \
  "grep -q 'one, refined on Mac A' '$DRHB/LESSONS.md' && grep -q 'two, refined on Mac B' '$DRHB/LESSONS.md'"
# And the index is REGENERATED from what the merge produced, never one side's copy kept whole.
check "#282 and the index is rebuilt from the merged lessons" \
  "grep -q 'one, refined on Mac A' '$DRHB/LESSONS-INDEX-proof-over-green.md' && grep -q 'two, refined on Mac B' '$DRHB/LESSONS-INDEX-proof-over-green.md'"
check "#282 and no conflict marker survives in the index" \
  "! grep -q '<<<<<<<' '$DRHB/LESSONS-INDEX-proof-over-green.md'"
# It SAYS it recovered. A rebase that stopped and was continued is worth one line: silence would
# make a run that recovered indistinguishable from one that never conflicted (L11, L98).
check "#282 and it says it rebuilt the generated files" \
  "line_has \"\$out_dr\" 'generated lessons index file' 'regenerated'"

# ---- THE SIBLING, AND THE MARKERS (claude-config#473) ----
# Not one conflict marker reaches a file a session loads, in the working tree or in what was
# committed, and BOTH conflicted files were rebuilt rather than the first one.
dr_markers(){ grep -l '^<<<<<<<' "$1"/LESSONS-INDEX-*.md 2>/dev/null | tr '\n' ' '; }
check "#473 no section file in the live config carries a conflict marker" \
  "[ -z \"\$(dr_markers '$DRHB')\" ]"
check "#473 and none was committed into the payload either" \
  "[ -z \"\$(dr_markers '$DRRB/payload')\" ]"
dr_committed="$(git -C "$DRRB" show "HEAD:payload/LESSONS-INDEX-data-safety.md" 2>/dev/null || true)"
check "#473 the committed sibling is the rebuilt rendering, not the conflicted one" \
  "! grep -q '^<<<<<<<' <<< \"\$dr_committed\" && grep -q 'eleven, refined on Mac B' <<< \"\$dr_committed\""
check "#473 and the sibling in the live config carries both Macs' work" \
  "grep -q 'ten, refined on Mac A' '$DRHB/LESSONS-INDEX-data-safety.md' && grep -q 'eleven, refined on Mac B' '$DRHB/LESSONS-INDEX-data-safety.md'"
# THE UNION, after a merge: every lesson exactly once across the files, none lost between two
# sections and none rendered into both.
dr_union(){ cat "$1"/LESSONS-INDEX-*.md 2>/dev/null | grep -oE '^- L[0-9]+\.' | grep -oE '[0-9]+' | sort -n; }
check "#473 the merged union is every lesson exactly once" \
  "[ -z \"\$(dr_union '$DRHB' | uniq -d)\" ] && [ \"\$(dr_union '$DRHB' | wc -l | tr -d ' ')\" = '4' ]"

# ---- AND A RENAMED SECTION LEAVES NOTHING BEHIND, ON EITHER MAC ----
# The generator removes it in the tree it writes, so the payload carries the deletion up; on the
# receiving Mac nothing copies a deletion, because the apply only ever writes files. What removes
# it there is that Mac's own generator, running over the lessons file it has just received.
check "#473 the other Mac starts out holding the file the old section name produced" \
  "[ -f '$DRHB/LESSONS-INDEX-data-safety.md' ] && grep -q '^@LESSONS-INDEX-data-safety\.md\$' '$DRHB/CLAUDE.md'"
python3 - "$DRHA/LESSONS.md" <<'DR_RENAME'
import sys
p = sys.argv[1]; t = open(p).read()
assert "## Data safety" in t
open(p, "w").write(t.replace("## Data safety", "## Keeping data"))
DR_RENAME
drsync "$DRHA" "$DRA" >/dev/null 2>&1
out_drr="$(drsync "$DRHB" "$DRRB")"
dbg "#473 the sync after the rename said: $out_drr"
check "#473 the renamed section arrives as its own file there" \
  "[ -f '$DRHB/LESSONS-INDEX-keeping-data.md' ] && grep -q '^- L10\.' '$DRHB/LESSONS-INDEX-keeping-data.md'"
check "#473 and the file the old name produced is gone on both sides" \
  "[ ! -f '$DRHB/LESSONS-INDEX-data-safety.md' ] && [ ! -f '$DRRB/payload/LESSONS-INDEX-data-safety.md' ]"
check "#473 and nothing there still imports it" \
  "! grep -q 'LESSONS-INDEX-data-safety' '$DRHB/CLAUDE.md'"
check "#473 the union after the rename is still every lesson exactly once" \
  "[ -z \"\$(dr_union '$DRHB' | uniq -d)\" ] && [ \"\$(dr_union '$DRHB' | wc -l | tr -d ' ')\" = '4' ]"

# THE STAND DOWN IS NO BROADER THAN THE REASON (L324). A conflict in a file nobody generates is
# still a conflict, and continuing through it would commit whichever side git happened to leave.
# A hook, not CLAUDE.md, since #845: two lines added to a top level rule file are merged entry by
# entry by the pull, so the rebase now merges them too, and this check is about a file nothing settles.
DRHC="$WORK/derived-homeC"; DRRC="$WORK/derived-repoC"
mkdir -p "$DRHA/hooks"; printf '#!/bin/sh\necho base\n' > "$DRHA/hooks/dr-hook.sh"
# A's two hook publishes land through fixture_land, not syncs of A's own (claude-config#2614): A never
# runs claude-sync again, and the run under test is C's.
fixture_land "$DRA" hooks/dr-hook.sh "$DRHA/hooks/dr-hook.sh"
git clone -q "$DRB" "$DRRC" 2>/dev/null
mkdir -p "$DRHC"; echo '{"hooks":{}}' > "$DRHC/settings.json"
env SYNC_DERIVED_MERGE_RULE=0 CLAUDE_HOME="$DRHC" SYNC_REPO="$DRRC" SYNC_NO_NOTIFY=1 \
  bash "$SCRIPT" pull >/dev/null 2>&1
printf '#!/bin/sh\necho A side says this\n' > "$DRHA/hooks/dr-hook.sh"
fixture_land "$DRA" hooks/dr-hook.sh "$DRHA/hooks/dr-hook.sh"
printf '#!/bin/sh\necho C side says something else entirely\n' > "$DRHC/hooks/dr-hook.sh"
out_drc="$(drsync "$DRHC" "$DRRC")"; drc_rc=$?
dbg "#282 a real content conflict said: $out_drc"
check "#282 a conflict in a file nobody generates or merges still stops" \
  "[ '$drc_rc' -ne 0 ] || case \"\$out_drc\" in *'reconcile by hand'*) true ;; *) false ;; esac"
section "== a diverged clone whose conflict is only in entry merged files is reconciled by sync (claude-config#845) =="
# On 2026-10-06 this Mac could not send for 16 hours (99 sends skipped). Its sync clone held a
# commit the shared repo had not seen, and the repo held one this clone did not have, and both had
# changed the same entry of mods/account-room-nicknames.json. `pull` refused, because it can only
# fast forward, and named `sync`; `sync` rebased, stopped on that file, aborted, and the send named
# `pull`. Each command named the other as the fix and neither could move, until somebody approved
# a hand reset of the clone.
#
# Both files here are ones the PULL already settles without a person: a top level rule file it
# merges entry by entry, and the nicknames, whose own mod merges the copy the apply sets aside. So
# the rebase settles them the same way rather than aborting, and any other conflicted path still
# aborts (L324). The fixture is the incident's shape: the commit stays local because the repo could
# not be reached when it was made, and the live file moves on past that commit afterwards.
unset SYNC_NO_GIT
EMB="$WORK/entrymerge-bare.git"; git init -q --bare "$EMB"
EMRA="$WORK/entrymerge-repoA"; git clone -q "$EMB" "$EMRA" 2>/dev/null
EMHA="$WORK/entrymerge-homeA"; mkdir -p "$EMHA/mods" "$EMHA/hooks"
echo '{"hooks":{}}' > "$EMHA/settings.json"
printf '# rules\n\n- shared rule\n' > "$EMHA/CLAUDE.md"
printf '#!/bin/sh\necho base\n' > "$EMHA/hooks/em-hook.sh"
em_nick(){ # em_nick <aaaa name> <aaaa at> <bbbb name> <bbbb at>
  printf '{\n  "v": 2,\n  "names": {\n    "aaaa": {"name":"%s","at":%s},\n    "bbbb": {"name":"%s","at":%s}\n  }\n}\n' "$1" "$2" "$3" "$4"
}
em_nick first 100 other 100 > "$EMHA/mods/account-room-nicknames.json"
emrun(){ # emrun <home> <repo> <command>
  env CLAUDE_HOME="$1" SYNC_REPO="$2" SYNC_HOSTNAME="$(basename "$1")" SYNC_NO_NOTIFY=1 bash "$SCRIPT" "$3" 2>&1
}
emrun "$EMHA" "$EMRA" sync >/dev/null
EMRB="$WORK/entrymerge-repoB"; git clone -q "$EMB" "$EMRB" 2>/dev/null
EMHB="$WORK/entrymerge-homeB"; mkdir -p "$EMHB"; echo '{"hooks":{}}' > "$EMHB/settings.json"
emrun "$EMHB" "$EMRB" pull >/dev/null
check "#845 both Macs start from the same published nicknames" \
  "grep -q '\"first\"' '$EMHB/mods/account-room-nicknames.json' && grep -q 'shared rule' '$EMHB/CLAUDE.md'"

# Mac A answers entry aaaa and appends a rule, and publishes.
em_nick fromA 300 other 100 > "$EMHA/mods/account-room-nicknames.json"
printf -- '- rule from Mac A\n' >> "$EMHA/CLAUDE.md"
emrun "$EMHA" "$EMRA" sync >/dev/null
# Mac B answers the SAME entry and appends a rule while the repo cannot be reached, so its commit
# stays in its clone. Then it answers another entry, so the live file is past its own commit.
em_nick fromB 200 other 100 > "$EMHB/mods/account-room-nicknames.json"
printf -- '- rule from Mac B\n' >> "$EMHB/CLAUDE.md"
git -C "$EMRB" remote set-url origin "$WORK/entrymerge-unreachable.git"
emrun "$EMHB" "$EMRB" sync >/dev/null
git -C "$EMRB" remote set-url origin "$EMB"
em_nick fromB 200 otherB 250 > "$EMHB/mods/account-room-nicknames.json"
em_branch="$(git -C "$EMRB" symbolic-ref --short HEAD)"
git -C "$EMRB" fetch -q origin
check "#845 the fixture really has diverged, which is what makes a pull refuse" \
  "[ \"\$(git -C '$EMRB' rev-list --count 'origin/$em_branch..HEAD')\" -gt 0 ] && [ \"\$(git -C '$EMRB' rev-list --count 'HEAD..origin/$em_branch')\" -gt 0 ]"
# And the two sides really do conflict on these files, or every check below measures a rebase that
# never stopped (L159).
em_probe="$WORK/entrymerge-probe"; git clone -q "$EMRB" "$em_probe" 2>/dev/null
git -C "$em_probe" fetch -q "$EMB" "$em_branch" 2>/dev/null
git -C "$em_probe" -c user.name=t -c user.email=t@t rebase FETCH_HEAD >/dev/null 2>&1
check "#845 the replayed commit conflicts on exactly the two entry merged files" \
  "[ \"\$(git -C '$em_probe' diff --name-only --diff-filter=U | sort | tr '\n' ' ')\" = 'payload/CLAUDE.md payload/mods/account-room-nicknames.json ' ]"

out_emp="$(emrun "$EMHB" "$EMRB" pull)"; emp_rc=$?
dbg "#845 pull on the diverged clone said: $out_emp"
check "#845 pull refuses the divergence and names the command that can reconcile it" \
  "[ $emp_rc -ne 0 ] && line_has \"\$out_emp\" 'have diverged' 'claude-sync sync'"
# The remedy is read OUT of the refusal and run, never retyped here, so a message naming the wrong
# command fails this rather than reading as advice (L406).
em_remedy="$(grep -oE 'claude-sync [a-z-]+' <<< "$out_emp" | awk 'END { print $2 }')"
check "#845 the remedy pull names is not pull itself" "[ -n '$em_remedy' ] && [ '$em_remedy' != 'pull' ]"
out_ems="$(emrun "$EMHB" "$EMRB" "$em_remedy")"; ems_rc=$?
dbg "#845 the named remedy ($em_remedy) said: $out_ems"
check "#845 the remedy completes rather than aborting the rebase" "[ $ems_rc -eq 0 ]"
check "#845 and it never names pull, the command that just refused, as the way out" \
  "out_lacks \"\$out_ems\" \"claude-sync pull\""
check "#845 and it never names itself as the way out either" \
  "out_lacks \"\$out_ems\" \"claude-sync sync\""
check "#845 and it is not left mid rebase" "[ ! -d '$EMRB/.git/rebase-merge' ] && [ ! -d '$EMRB/.git/rebase-apply' ]"
git -C "$EMRB" fetch -q origin
check "#845 both sides end in step: nothing here the repo lacks, nothing there this clone lacks" \
  "[ \"\$(git -C '$EMRB' rev-list --count 'origin/$em_branch..HEAD')\" = 0 ] && [ \"\$(git -C '$EMRB' rev-list --count 'HEAD..origin/$em_branch')\" = 0 ]"
# The rule file is merged entry by entry, both rules kept once each, and published.
em_rules="$(git -C "$EMB" show "$em_branch:payload/CLAUDE.md")"
check "#845 the shared CLAUDE.md carries both Macs' rules" \
  "grep -q 'rule from Mac A' <<< \"\$em_rules\" && grep -q 'rule from Mac B' <<< \"\$em_rules\""
check "#845 and each exactly once, with no conflict marker" \
  "[ \"\$(grep -c 'rule from Mac' <<< \"\$em_rules\")\" = 2 ] && ! grep -q '^<<<<<<<' <<< \"\$em_rules\""
check "#845 and the live CLAUDE.md here holds both, each once" \
  "[ \"\$(grep -c 'rule from Mac' '$EMHB/CLAUDE.md')\" = 2 ] && grep -q 'rule from Mac A' '$EMHB/CLAUDE.md'"
# The nicknames: the shared copy holds A's answer, never a conflict marker, and every answer B gave
# is still on this Mac, in the copy its mod merges back (a name over a skip, the later of two names).
em_nicks="$(git -C "$EMB" show "$em_branch:payload/mods/account-room-nicknames.json")"
check "#845 the shared nicknames are A's answer, whole, never a conflict marker" \
  "grep -q '\"fromA\"' <<< \"\$em_nicks\" && ! grep -q '^<<<<<<<' <<< \"\$em_nicks\""
em_copy="$EMHB/mods/account-room-nicknames.json.conflict-$(basename "$EMHB")"
check "#845 no answer B gave is lost: both are in the copy its mod merges back" \
  "grep -q '\"fromB\"' '$em_copy' && grep -q '\"otherB\"' '$em_copy'"
check "#845 and that copy is one the mod reads, by the prefix it looks for" \
  "grep -qF \"COPY_PREFIX = 'account-room-nicknames.json.conflict-'\" '$(dirname "$SCRIPT")/payload/mods/account-room/hooks/register.tsx'"
# It says the rebase settled each file, in that file's own terms, rather than staying silent about
# it: a run that recovered must not read like one that never conflicted (L11, L98).
check "#845 it says the rule file was merged inside the rebase" \
  "line_has \"\$out_ems\" 'CLAUDE\.md' 'had not seen' 'merged entry by entry'"
check "#845 and that the nicknames went to the mod that owns them" \
  "line_has \"\$out_ems\" 'mods/account-room-nicknames\.json' 'had not seen' 'mod that owns'"
# And the apply does not call a file its own mod merges one that could NOT be merged.
check "#845 the apply names the nicknames copy as the mod's to merge, not as unmergeable" \
  "line_has \"\$out_ems\" 'mods/account-room-nicknames\.json' 'merges the two entry by entry at its next session start' && ! grep -q 'could NOT be merged.*account-room-nicknames' <<< \"\$out_ems\""

# A push while diverged names a command that can actually receive: never pull, which refuses a
# diverged clone (L111). Measured again in the same shape, on a fresh pair of clones. Until #855 the
# file was held back here, because this Mac's own offline commit read as the shared repo's change,
# and that hold back message carried the remedy. Only the shared repo's commits count now, so
# nothing is held back and the refused push itself says what happened and what to run.
EMRC="$WORK/entrymerge-repoC"; git clone -q "$EMB" "$EMRC" 2>/dev/null
EMHC="$WORK/entrymerge-homeC"; mkdir -p "$EMHC"; echo '{"hooks":{}}' > "$EMHC/settings.json"
emrun "$EMHC" "$EMRC" pull >/dev/null
em_nick fromA2 400 other 100 > "$EMHA/mods/account-room-nicknames.json"
emrun "$EMHA" "$EMRA" sync >/dev/null
em_nick fromC 350 other 100 > "$EMHC/mods/account-room-nicknames.json"
git -C "$EMRC" remote set-url origin "$WORK/entrymerge-unreachable.git"
emrun "$EMHC" "$EMRC" sync >/dev/null
git -C "$EMRC" remote set-url origin "$EMB"
em_nick fromC 350 otherC 360 > "$EMHC/mods/account-room-nicknames.json"
out_emh="$(emrun "$EMHC" "$EMRC" push)"
dbg "#845 push on a diverged clone said: $out_emh"
check "#845 a refused push on a diverged clone says it published nothing and names sync, not pull" \
  "line_has \"\$out_emh\" 'NOT published' 'has not seen' 'claude-sync sync' && out_lacks \"\$out_emh\" \"claude-sync pull\""
check "#855 and this Mac's own offline commit no longer holds the file back" \
  "out_lacks \"\$out_emh\" 'NOT publishing'"
em_remedy2="$(grep 'NOT published' <<< "$out_emh" | grep -oE 'claude-sync [a-z-]+' | awk 'END { print $2 }')"
out_emh2="$(emrun "$EMHC" "$EMRC" "$em_remedy2")"; emh2_rc=$?
dbg "#845 the push's remedy ($em_remedy2) said: $out_emh2"
git -C "$EMRC" fetch -q origin
check "#845 and running the command it names brings that clone in step too" \
  "[ $emh2_rc -eq 0 ] && [ \"\$(git -C '$EMRC' rev-list --count 'HEAD...origin/$em_branch')\" = 0 ]"

# THE STAND DOWN IS NO BROADER THAN THE REASON (L324). The same nickname clash beside a conflicted
# file nobody merges entry by entry still aborts, leaves the clone as it was, and names no command
# that cannot help.
EMRD="$WORK/entrymerge-repoD"; git clone -q "$EMB" "$EMRD" 2>/dev/null
EMHD="$WORK/entrymerge-homeD"; mkdir -p "$EMHD"; echo '{"hooks":{}}' > "$EMHD/settings.json"
emrun "$EMHD" "$EMRD" pull >/dev/null
em_nick fromA3 500 other 100 > "$EMHA/mods/account-room-nicknames.json"
printf '#!/bin/sh\necho A\n' > "$EMHA/hooks/em-hook.sh"
emrun "$EMHA" "$EMRA" sync >/dev/null
em_nick fromD 450 other 100 > "$EMHD/mods/account-room-nicknames.json"
printf '#!/bin/sh\necho D\n' > "$EMHD/hooks/em-hook.sh"
git -C "$EMRD" remote set-url origin "$WORK/entrymerge-unreachable.git"
emrun "$EMHD" "$EMRD" sync >/dev/null
git -C "$EMRD" remote set-url origin "$EMB"
em_before_d="$(git -C "$EMRD" rev-parse HEAD)"
out_emd="$(emrun "$EMHD" "$EMRD" sync)"; emd_rc=$?
dbg "#845 a conflict beside a file nobody merges said: $out_emd"
check "#845 a conflict also in a file nobody merges entry by entry still aborts" \
  "[ $emd_rc -ne 0 ] && line_has \"\$out_emd\" 'reconcile by hand' 'claude-sync status'"
check "#845 and that abort leaves the clone where it was, not mid rebase" \
  "[ \"\$(git -C '$EMRD' rev-parse HEAD)\" = '$em_before_d' ] && [ ! -d '$EMRD/.git/rebase-merge' ]"
check "#845 and it names neither pull nor sync as the way out" \
  "out_lacks \"\$out_emd\" \"claude-sync (pull|sync)\""

# A rule file BOTH Macs created has no common base, and merging against an empty one keeps both
# whole copies as one add/add hunk. So that conflict still aborts rather than writing it twice.
EMRE="$WORK/entrymerge-repoE"; git clone -q "$EMB" "$EMRE" 2>/dev/null
EMHE="$WORK/entrymerge-homeE"; mkdir -p "$EMHE"; echo '{"hooks":{}}' > "$EMHE/settings.json"
emrun "$EMHE" "$EMRE" pull >/dev/null
printf -- '- rule from Mac A\n@EMNEW.md\n' >> "$EMHA/CLAUDE.md"; printf '# new\n- written on Mac A\n' > "$EMHA/EMNEW.md"
# A's last publish, so it lands through fixture_land rather than a sync of A's own (claude-config#2614).
fixture_land "$EMRA" CLAUDE.md "$EMHA/CLAUDE.md" EMNEW.md "$EMHA/EMNEW.md"
cp "$EMHA/CLAUDE.md" "$EMHE/CLAUDE.md"; printf '# new\n- written on Mac E\n' > "$EMHE/EMNEW.md"
git -C "$EMRE" remote set-url origin "$WORK/entrymerge-unreachable.git"
emrun "$EMHE" "$EMRE" sync >/dev/null
git -C "$EMRE" remote set-url origin "$EMB"
em_new_a="$(git -C "$EMB" show "$em_branch:payload/EMNEW.md" 2>/dev/null || true)"
em_new_e="$(git -C "$EMRE" show HEAD:payload/EMNEW.md 2>/dev/null || true)"
check "#845 the fixture: both Macs really did create EMNEW.md" \
  "grep -q 'Mac A' <<< \"\$em_new_a\" && grep -q 'Mac E' <<< \"\$em_new_e\""
out_eme="$(emrun "$EMHE" "$EMRE" sync)"; eme_rc=$?
dbg "#845 a rule file both Macs created said: $out_eme"
check "#845 a rule file both Macs created is not merged into two whole copies" \
  "[ $eme_rc -ne 0 ] && line_has \"\$out_eme\" 'reconcile by hand' 'EMNEW\.md'"
section "== the sync path reports what arrived, the same way pull does (claude-config#283) =="
# do_pull calls summarize_applied, which lists what landed and adds the start-a-new-session notice
# when an arriving file cannot be seen by a running session. do_sync called neither: its only
# report was the fixed "Synced (sent local changes, pulled remote...)" line.
#
# So the path that RECEIVES the most reported the least. On 2026-09-03 a reconcile delivered 20
# commits and 82 payload files, including CLAUDE.md, RTK.md, LESSONS.md and LESSONS-INDEX.md, and
# printed no list of what landed and no notice. The sync-config skill deliberately tells Claude not
# to invent its own version of that notice, because the script owns the decision, so on this path
# the notice did not exist at all and had to be reconstructed from git by hand. A silent path
# passes every check there is (L98).
unset SYNC_NO_GIT
SRB="$WORK/syncreport-bare.git"; git init -q --bare "$SRB"
SRA="$WORK/syncreport-repoA"; git clone -q "$SRB" "$SRA" 2>/dev/null
SRHA="$WORK/syncreport-homeA"; mkdir -p "$SRHA/hooks"
echo '{"hooks":{}}' > "$SRHA/settings.json"
printf '# rules\n@RTK.md\n' > "$SRHA/CLAUDE.md"
printf '# rtk\nfirst\n' > "$SRHA/RTK.md"
CLAUDE_HOME="$SRHA" SYNC_REPO="$SRA" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync >/dev/null 2>&1

SRRB="$WORK/syncreport-repoB"; git clone -q "$SRB" "$SRRB" 2>/dev/null
SRHB="$WORK/syncreport-homeB"; mkdir -p "$SRHB/hooks"
echo '{"hooks":{}}' > "$SRHB/settings.json"
CLAUDE_HOME="$SRHB" SYNC_REPO="$SRRB" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >/dev/null 2>&1

# Mac A changes a RULE file, which is the class the notice exists for: a session already running
# keeps the copy it loaded at startup and cannot see the new one.
printf '# rtk\nsecond, changed on Mac A\n' > "$SRHA/RTK.md"
fixture_land "$SRA" RTK.md "$SRHA/RTK.md"

out_sr="$(CLAUDE_HOME="$SRHB" SYNC_REPO="$SRRB" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync 2>&1)"
dbg "#283 the receiving sync said: $out_sr"
# The file really did arrive, or every check below is about a sync that received nothing (L100).
check "#283 the rule file really did arrive on the receiving Mac" \
  "grep -q 'second, changed on Mac A' '$SRHB/RTK.md'"
check "#283 a sync that receives says what arrived" \
  "line_has \"\$out_sr\" 'Received changes' 'shared repo'"
# The summary ROW, not any line that happens to mention the file: the notice below names it too,
# so a loose pattern is answered by the wrong half of the output and this check passed before the
# fix that made it true (L135, L63).
check "#283 and names the file it wrote, as a row in the list" \
  "line_has \"\$out_sr\" '^ +[a-z]+ +RTK\\.md$'  'RTK'"
check "#283 and carries the start a new session notice" \
  "line_has \"\$out_sr\" 'Start a new Claude Code session' 'RTK.md'"
# It still says the thing it always said, so nothing that reads the closing line breaks.
check "#283 and still prints its own closing line" \
  "line_has \"\$out_sr\" 'Synced' 'pulled remote'"

# A sync that received NOTHING must not claim it did. "Received changes" over an empty apply is the
# same defect one step along (L98, L11).
out_sr2="$(CLAUDE_HOME="$SRHB" SYNC_REPO="$SRRB" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync 2>&1)"
dbg "#283 the second, empty sync said: $out_sr2"
check "#283 a sync that received nothing says so instead" \
  "line_has \"\$out_sr2\" 'Already up to date' 'nothing on this Mac'"
check "#283 and does not carry a new session notice over an empty apply" \
  "out_lacks \"\$out_sr2\" 'Start a new Claude Code session'"

section "== a disposable clone is neither registered nor reported on (claude-config#295) =="
# The register is appended to and never pruned, by design: pruning is a read modify write over the
# one record saying where the other clones are. So one hand made debug scenario under /private/tmp
# put a throwaway checkout into it permanently, and every pull afterwards ended with "the checkout
# at /private/tmp/dbg/B is on a commit this clone has never seen ... Run 'git -C ... fetch' there".
# That line carries no action anybody would take, and a notice with no remedy printed on every run
# is what teaches a reader to skip the whole report.
#
# SYNC_TEMP_ROOTS is UNSET for this section, so what is measured is the list that actually ships
# rather than the suite-wide stand-in (L322). The fixture therefore has to live under the real temp
# directory, which is where WORK already is.
TMPCL_REG="$WORK/tempclone-registry"
TMPCL_H="$WORK/tempclone-home"; mkdir -p "$TMPCL_H"; echo '{"hooks":{}}' > "$TMPCL_H/settings.json"
TMPCL_A="$WORK/tempclone-A"; mkdir -p "$TMPCL_A/payload"; cp "$SCRIPT" "$TMPCL_A/claude-sync"
TMPCL_LA="$WORK/tempclone-agents"; mkdir -p "$TMPCL_LA"
TMPCL_REAL="$(cd "$TMPCL_A" && pwd -P)"
: > "$TMPCL_REG"

tmpcl_pull(){ # tmpcl_pull [extra env assignments...] -> a run that takes the lock
  env SYNC_CLONE_REGISTRY="$TMPCL_REG" SYNC_LAUNCHAGENTS="$TMPCL_LA" CLAUDE_HOME="$TMPCL_H" \
      SYNC_REPO="$TMPCL_A" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 "$@" bash "$SCRIPT" pull >/dev/null 2>&1
}

# The fixture really is under a disposable root, or the refusal below is about nothing (L159).
check "#295 the fixture clone really does sit under the temp directory" \
  "case '$TMPCL_REAL' in /private/var/folders/*|/var/folders/*|/private/tmp/*|/tmp/*|/var/tmp/*) true ;; *) false ;; esac"

# UNSET, never `env SYNC_TEMP_ROOTS=`: an empty value is an empty LIST, which exempts every path,
# and the check below would then pass for the opposite of the reason it claims.
: > "$TMPCL_REG"
( unset SYNC_TEMP_ROOTS; tmpcl_pull )
check "#295 a clone under a disposable directory is not written down" \
  "[ ! -s '$TMPCL_REG' ]"

# THE CONTROL. The same clone, the same run, with only the rule changed: it registers. Without it
# a refusal is satisfied by a run that never registers anything, whatever the reason (L159, L98).
: > "$TMPCL_REG"
tmpcl_pull
check "#295 the control: with the rule pointed elsewhere the same clone does register" \
  "grep -qxF '$TMPCL_REAL' '$TMPCL_REG'"

# And the entries already recorded, which nothing prunes, go quiet. Written by hand into the
# register because that is exactly the state a Mac is in today: the line is there and the refusal
# above cannot remove it.
printf '%s\n' "$TMPCL_REAL" > "$TMPCL_REG"
printf 'failed\t%s\t7\t?\t?\n' "$(date +%s)" > "$TMPCL_A/.hook-tests"
TMPCL_B="$WORK/tempclone-B"; mkdir -p "$TMPCL_B/payload"; cp "$SCRIPT" "$TMPCL_B/claude-sync"
tmpcl_status(){ # tmpcl_status [extra env assignments...]
  env SYNC_CLONE_REGISTRY="$TMPCL_REG" SYNC_LAUNCHAGENTS="$TMPCL_LA" CLAUDE_HOME="$TMPCL_H" \
      SYNC_REPO="$TMPCL_B" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 "$@" bash "$SCRIPT" status 2>&1
}
out_tmpcl="$( unset SYNC_TEMP_ROOTS; tmpcl_status )"
dbg "#295 status with a disposable clone already in the register: $out_tmpcl"
check "#295 a disposable clone already recorded is not reported on" \
  "! line_has \"\$out_tmpcl\" 'another clone' '$TMPCL_REAL'"

# THE CONTROL for that half too: the same register, the same status, only the rule changed.
out_tmpcl2="$(tmpcl_status)"
dbg "#295 the same status with the rule pointed elsewhere: $out_tmpcl2"
check "#295 the control: with the rule pointed elsewhere that clone IS reported on" \
  "line_has \"\$out_tmpcl2\" 'another clone' '$TMPCL_REAL'"
section "== the rtk fingerprint is derived from the hook that landed, not carried beside it (claude-config#296) =="
# rtk keeps a sha256 of hooks/rtk-rewrite.sh in hooks/.rtk-hook.sha256 and REFUSES TO RUN AT ALL
# when the two disagree: no rewriting, and a tampering banner on every Bash command. Observed
# 2026-09-02 in a trypennie session, which lost its command path entirely and worked around it by
# calling binaries by absolute path, with a failure that reads as the tool being broken rather than
# as a fingerprint mismatch.
#
# Both files are carried in the payload, so they normally arrive together, and test-rtk-rewrite.sh
# keeps the SOURCE pair honest on every run. What nothing did was hold them in step on a DEPLOYED
# Mac: whatever reason the two arrive out of step for, the result is a Mac with no working Bash
# rewriting until somebody diagnoses a hash.
#
# So the installed baseline is DERIVED from the installed hook, the way the lessons index is
# derived from the lessons. The two cannot then disagree on a Mac, and a payload that arrives out
# of step is reported rather than silently corrected, because that is a real defect in the source
# and the suite that guards it has to be told (L11).
RTKB_HOME="$WORK/rtkbase-home"; mkdir -p "$RTKB_HOME/hooks"
RTKB_REPO="$WORK/rtkbase-repo"; mkdir -p "$RTKB_REPO/payload/hooks"
printf '#!/usr/bin/env bash\n# the customised rewriter\nexit 0\n' > "$RTKB_REPO/payload/hooks/rtk-rewrite.sh"
RTKB_WANT="$(shasum -a 256 "$RTKB_REPO/payload/hooks/rtk-rewrite.sh" | awk '{print $1}')"

rtkb_pull(){ CLAUDE_HOME="$RTKB_HOME" SYNC_REPO="$RTKB_REPO" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 \
               SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull 2>&1; }
rtkb_installed(){ awk 'NR==1{print $1}' "$RTKB_HOME/hooks/.rtk-hook.sha256" 2>/dev/null; }

# A payload whose baseline describes a DIFFERENT hook, which is the state that takes a Mac's
# command path out.
printf '%s  rtk-rewrite.sh\n' "0000000000000000000000000000000000000000000000000000000000000000" \
  > "$RTKB_REPO/payload/hooks/.rtk-hook.sha256"
out_rtkb="$(rtkb_pull)"
dbg "#296 pull with a stale baseline said: $out_rtkb"
check "#296 the installed baseline describes the hook that actually landed" \
  "[ \"\$(rtkb_installed)\" = '$RTKB_WANT' ]"
# Matched on wording only this notice has. `rtk` and `rtk-rewrite.sh` both appear in the list of
# files the pull applied, on one line, so the loose form was answered by the wrong half of the
# output and passed before the notice existed (L135, L63).
check "#296 and the run names the mismatch rather than refusing generically" \
  "line_has \"\$out_rtkb\" 'rtk fingerprint' 'rebuilt from the hook' '$RTKB_WANT'"
check "#296 and says what it would have cost" \
  "line_has \"\$out_rtkb\" 'rtk' '(refuse|refusing)'"

# A payload that is IN STEP must not gain a notice, or the line becomes noise on every pull and
# stops meaning anything (L36).
printf '%s  rtk-rewrite.sh\n' "$RTKB_WANT" > "$RTKB_REPO/payload/hooks/.rtk-hook.sha256"
rm -rf "$RTKB_HOME/hooks/.rtk-hook.sha256"
out_rtkb2="$(rtkb_pull)"
dbg "#296 pull with a correct baseline said: $out_rtkb2"
check "#296 a payload already in step installs the same baseline" \
  "[ \"\$(rtkb_installed)\" = '$RTKB_WANT' ]"
check "#296 and says nothing about it" \
  "out_lacks \"\$out_rtkb2\" 'rtk-rewrite.sh'"

# A payload carrying NO baseline at all still leaves the deployed Mac in step, because rtk refuses
# on a mismatch and establishes one on an absence: the absent case is the recoverable one, and the
# mismatch is what has to be prevented.
rm -f "$RTKB_REPO/payload/hooks/.rtk-hook.sha256" "$RTKB_HOME/hooks/.rtk-hook.sha256"
rtkb_pull >/dev/null 2>&1
check "#296 a payload with no baseline still leaves one describing the installed hook" \
  "[ \"\$(rtkb_installed)\" = '$RTKB_WANT' ]"

# And with NO hook there is nothing to describe, so nothing is invented: a baseline naming a hook
# that is not there is a claim about a file nobody has (L98).
RTKN_HOME="$WORK/rtkbase-nohook-home"; mkdir -p "$RTKN_HOME/hooks"
RTKN_REPO="$WORK/rtkbase-nohook-repo"; mkdir -p "$RTKN_REPO/payload/hooks"
printf '# something else\n' > "$RTKN_REPO/payload/hooks/other.sh"
CLAUDE_HOME="$RTKN_HOME" SYNC_REPO="$RTKN_REPO" SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 \
  SYNC_NO_HOOK_TESTS=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#296 no rewriter means no baseline is invented" \
  "[ ! -e '$RTKN_HOME/hooks/.rtk-hook.sha256' ]"

section "== the send keeps a registration the payload holds and this Mac has not applied (claude-config#300) =="
# stage_local_to_payload rebuilds payload/settings.hooks.json WHOLESALE from ~/.claude/settings.json,
# with no three-way merge, and it runs BEFORE apply_payload_to_local. So anything the payload
# already holds that this Mac has not yet applied is destroyed by the staging, and the mirror's own
# locally-ahead protection does not cover this file because it is regenerated rather than mirrored.
#
# Traced in the history, not read off the code: eb6ce56 registered payload-revert-warning.sh, and
# f0cd3c7, a sync commit at 2026-09-03 15:21, deleted exactly those five lines and touched nothing
# else. The hook and its test both travelled; only the line that activates it was lost, so it
# shipped inert. The one thing that noticed was the wiring check inside that hook's own suite.
#
# The apply side has merged three ways since claude-config#13 for the mirror image of this reason,
# and its comment says so. This is that rule written on the other side, sharing the code that
# APPLIES it rather than only the shape of it (L370, L263).
unset SYNC_NO_GIT
SHB="$WORK/sendhooks-bare.git"; git init -q --bare "$SHB"
SHA_R="$WORK/sendhooks-repoA"; git clone -q "$SHB" "$SHA_R" 2>/dev/null
SHA_H="$WORK/sendhooks-homeA"; mkdir -p "$SHA_H/hooks"
SHB_R="$WORK/sendhooks-repoB"
SHB_H="$WORK/sendhooks-homeB"; mkdir -p "$SHB_H/hooks"

# sh_settings is defined in the preamble: three sections call it, and two of them ran in shards
# that never ran this one (claude-config#1044).
sh_registers(){ # sh_registers <settings-or-fragment file> <command> -> 0 when it names it
  grep -qF "$2" "$1" 2>/dev/null
}
sh_sync(){ CLAUDE_HOME="$1" SYNC_REPO="$2" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync >/dev/null 2>&1; }
sh_send(){ CLAUDE_HOME="$1" SYNC_REPO="$2" SYNC_NO_NOTIFY=1 bash "$SCRIPT" send >/dev/null 2>&1; }

# A publishes the base: one hook, X.
sh_settings "$SHA_H" "__CLAUDE_HOME__/hooks/xray.sh"
printf '#!/usr/bin/env bash\n' > "$SHA_H/hooks/xray.sh"
sh_sync "$SHA_H" "$SHA_R"
git clone -q "$SHB" "$SHB_R" 2>/dev/null
CLAUDE_HOME="$SHB_H" SYNC_REPO="$SHB_R" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#300 B starts from the published base" \
  "sh_registers '$SHB_H/settings.json' 'hooks/xray.sh'"

# A then registers Y and publishes it. B has NOT applied that yet.
sh_settings "$SHA_H" "__CLAUDE_HOME__/hooks/xray.sh" "__CLAUDE_HOME__/hooks/yankee.sh"
printf '#!/usr/bin/env bash\n' > "$SHA_H/hooks/yankee.sh"
sh_sync "$SHA_H" "$SHA_R"

# B's PAYLOAD is brought forward by git alone, with no apply, which is exactly the state a rebase
# inside a sync leaves it in: the payload holds Y and ~/.claude does not.
# The branch is DERIVED, never written down: `git init` names it from whatever the machine's git
# is configured to use, and a hardcoded name makes the pull a no-op that leaves the fixture in the
# state the check is asserting against, so it would fail for a reason unrelated to its subject.
SHB_BRANCH="$(git -C "$SHB_R" symbolic-ref --short HEAD 2>/dev/null || echo main)"
git -C "$SHB_R" pull -q --ff-only origin "$SHB_BRANCH" 2>/dev/null
check "#300 B's payload holds the registration its config has not seen" \
  "sh_registers '$SHB_R/payload/settings.hooks.json' 'hooks/yankee.sh'"
check "#300 and B's own config really does not have it yet" \
  "! sh_registers '$SHB_H/settings.json' 'hooks/yankee.sh'"

# B reconciles. This is the moment the registration was lost.
#
# `sync`, not `send`: do_send already refuses outright when the repo holds changes this Mac has not
# applied, and its comment says why. do_sync has no such guard, because it is the command that
# RECONCILES, and its send half runs first. That is the hole, and pointing this at `send` measured
# the guard that already works instead (measured: the first version of this fixture did exactly
# that and passed before anything was fixed).
sh_sync "$SHB_H" "$SHB_R"
check "#300 a reconcile does not drop a registration this Mac has not applied yet" \
  "sh_registers '$SHB_R/payload/settings.hooks.json' 'hooks/yankee.sh'"
check "#300 and the entry this Mac does have is still there" \
  "sh_registers '$SHB_R/payload/settings.hooks.json' 'hooks/xray.sh'"

# THE CONTROL, and it is what stops the fix becoming "never remove anything" (L324). An entry this
# Mac genuinely REMOVED is in the base and absent locally, which is a different thing from one it
# has never seen, and it must still go.
CLAUDE_HOME="$SHB_H" SYNC_REPO="$SHB_R" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#300 B has now applied both, so both are in its base" \
  "sh_registers '$SHB_H/settings.json' 'hooks/yankee.sh'"
sh_settings "$SHB_H" "__CLAUDE_HOME__/hooks/yankee.sh"
sh_sync "$SHB_H" "$SHB_R"
check "#300 an entry this Mac deliberately removed is still removed" \
  "! sh_registers '$SHB_R/payload/settings.hooks.json' 'hooks/xray.sh'"
check "#300 and the one it kept is untouched" \
  "sh_registers '$SHB_R/payload/settings.hooks.json' 'hooks/yankee.sh'"

section "== a merged registration keeps the matcher group it was declared in (claude-config#409) =="
# merge_hook_blocks kept a registration one side had not seen, which is right, but appended it to
# the event's FIRST group whatever matcher it came from. On 2026-09-17 a sync from a Mac that had
# not applied the Playwright gate moved it from its mcp__playwright__ group into the Bash group, so
# the gate stopped firing for Playwright calls, and the same merge had already folded the Edit and
# Write groups into Bash on 2026-09-11 (#400). The #300 section above uses ONE matcher throughout,
# where the first group is always the right one, so it could not see this (L483).
#
# Both directions share the merge, so both are driven: the send, which is the incident, and the
# apply, where this Mac's own unsent registration is the secondary side.
unset SYNC_NO_GIT
MGB="$WORK/matchgroup-bare.git"; git init -q --bare "$MGB"
MGA_R="$WORK/matchgroup-repoA"; git clone -q "$MGB" "$MGA_R" 2>/dev/null
MGA_H="$WORK/matchgroup-homeA"; mkdir -p "$MGA_H/hooks"
MGB_R="$WORK/matchgroup-repoB"
MGB_H="$WORK/matchgroup-homeB"; mkdir -p "$MGB_H/hooks"

mg_settings(){ # mg_settings <home> <matcher=command,command> ...  -> one PreToolUse group per argument
  local home="$1"; shift
  python3 - "$home/settings.json" "$@" <<'PY_MG'
import json, sys
out, specs = sys.argv[1], sys.argv[2:]
groups = []
for spec in specs:
    matcher, cmds = spec.split("=", 1)
    groups.append({"matcher": matcher,
                   "hooks": [{"type": "command", "command": c} for c in cmds.split(",")]})
json.dump({"hooks": {"PreToolUse": groups}}, open(out, "w"), indent=2)
PY_MG
}
# mg_group_of <settings-or-fragment file> <command> -> the matcher of every group naming it, one per line
mg_group_of(){
  jq -r --arg c "$2" '.hooks.PreToolUse[]? | select(any(.hooks[]?; (.command // "") | endswith($c))) | .matcher // "<none>"' "$1" 2>/dev/null
}
mg_sync(){ CLAUDE_HOME="$1" SYNC_REPO="$2" SYNC_NO_NOTIFY=1 bash "$SCRIPT" sync >/dev/null 2>&1; }

# A publishes the base: one Bash hook.
mg_settings "$MGA_H" "Bash=__CLAUDE_HOME__/hooks/bashgate.sh"
printf '#!/usr/bin/env bash\n' > "$MGA_H/hooks/bashgate.sh"
mg_sync "$MGA_H" "$MGA_R"
git clone -q "$MGB" "$MGB_R" 2>/dev/null
CLAUDE_HOME="$MGB_H" SYNC_REPO="$MGB_R" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#409 B starts from the published base" \
  "[ \"\$(mg_group_of '$MGB_H/settings.json' 'hooks/bashgate.sh')\" = Bash ]"

# A registers a gate under a DIFFERENT matcher and publishes it. B has not applied it.
mg_settings "$MGA_H" "Bash=__CLAUDE_HOME__/hooks/bashgate.sh" "mcp__playwright__.*=__CLAUDE_HOME__/hooks/pwgate.sh"
printf '#!/usr/bin/env bash\n' > "$MGA_H/hooks/pwgate.sh"
mg_sync "$MGA_H" "$MGA_R"
MGB_BRANCH="$(git -C "$MGB_R" symbolic-ref --short HEAD 2>/dev/null || echo main)"
git -C "$MGB_R" pull -q --ff-only origin "$MGB_BRANCH" 2>/dev/null
check "#409 B's payload holds the gate in its own group before B reconciles" \
  "[ \"\$(mg_group_of '$MGB_R/payload/settings.hooks.json' 'hooks/pwgate.sh')\" = 'mcp__playwright__.*' ]"

# B reconciles: the send half merges B's config (primary, no gate) with the payload (secondary).
mg_sync "$MGB_H" "$MGB_R"
check "#409 the send keeps the gate in its own matcher group, and only there" \
  "[ \"\$(mg_group_of '$MGB_R/payload/settings.hooks.json' 'hooks/pwgate.sh')\" = 'mcp__playwright__.*' ]"
check "#409 and the Bash group still holds only its own hook" \
  "[ \"\$(jq -c '[.hooks.PreToolUse[] | select(.matcher == \"Bash\") | .hooks[].command]' '$MGB_R/payload/settings.hooks.json')\" = '[\"__CLAUDE_HOME__/hooks/bashgate.sh\"]' ]"

# The apply direction. B now has both; B registers its OWN gate under a third matcher and does not
# send it, then pulls something new from A. What arrives is primary and B's unsent gate is secondary.
CLAUDE_HOME="$MGB_H" SYNC_REPO="$MGB_R" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >/dev/null 2>&1
# With its script, as a real gate has: a line naming a missing script is never installed (#1913).
printf '#!/usr/bin/env bash\n' > "$MGB_H/hooks/editgate.sh"
jq '.hooks.PreToolUse += [{"matcher": "Edit|Write", "hooks": [{"type": "command", "command": "'"$MGB_H"'/hooks/editgate.sh"}]}]' \
  "$MGB_H/settings.json" > "$MGB_H/settings.json.new" && mv "$MGB_H/settings.json.new" "$MGB_H/settings.json"
printf '#!/usr/bin/env bash\n' > "$MGA_H/hooks/extra.sh"
mg_settings "$MGA_H" "Bash=__CLAUDE_HOME__/hooks/bashgate.sh,__CLAUDE_HOME__/hooks/extra.sh" "mcp__playwright__.*=__CLAUDE_HOME__/hooks/pwgate.sh"
mg_sync "$MGA_H" "$MGA_R"
CLAUDE_HOME="$MGB_H" SYNC_REPO="$MGB_R" SYNC_NO_NOTIFY=1 bash "$SCRIPT" pull >/dev/null 2>&1
check "#409 the apply really brought the new registration in" \
  "[ \"\$(mg_group_of '$MGB_H/settings.json' 'hooks/extra.sh')\" = Bash ]"
check "#409 the apply keeps this Mac's unsent gate in its own matcher group, and only there" \
  "[ \"\$(mg_group_of '$MGB_H/settings.json' 'hooks/editgate.sh')\" = 'Edit|Write' ]"
check "#409 and the arriving gate is still in its own group on this Mac" \
  "[ \"\$(mg_group_of '$MGB_H/settings.json' 'hooks/pwgate.sh')\" = 'mcp__playwright__.*' ]"

suite_alone_result
