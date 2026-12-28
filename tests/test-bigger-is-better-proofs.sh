#!/usr/bin/env bash
# The bigger is better guard's refusing paths, each proved once on the REAL Claude Code installed on
# this Mac (claude-config#4185). The mod's own tests run in `claude plugin test`, whose engine is a
# stand in: it cannot say that a refusal reaches a real session, that a real subagent's call carries
# the agent the guard judges by, or that a real picker's answer is the one a claim is taken under.
#
# A proof is one headless `claude -p` session in a scratch home, with mod-kit and the guard copied
# from this checkout as its only mods (the other guards too, for the proof beside them), its model
# the scripted stand in tests/sleep-real-engine-model.py on 127.0.0.1 with a key that is not a real
# one, so it spends no tokens and needs no network. tests/bigger-is-better-proofs.py holds the
# proofs and says what each session is sent. Its repositories are made outside every system temp
# folder, under ~/.cache, because the guard never refuses a change in a repository under one, and
# are removed when the suite ends. The proofs are run with git variables that name an unrelated
# repository, as a push hook hands its children the caller's: a session is given none of them, and
# the suite checks that repository is left as it was made.
#
# What it proves: hold and claim; hold and exempt, with the exemption's line and its record; an
# exemption crossing its bar; a hold with the area check, ask before saving and the design round
# guard loaded beside it; the builder's claim; a builder with no dispatch, and one that never
# claims, each refused; a dispatch that names no issue refused; one agent investigating two items,
# where a pick on one passes no builder of the other; the merge hold; the away release; the failure
# line, with git broken and with git too slow to answer; the off switch; the baseline; a Mac seeded under an older rule seeded
# again, with the pass that rule no longer gives ended and the one it gives standing; the
# three places a change is written down and never refused (a reviewer's branch, one ending
# -throwaway and one under review/, a repository under a system temp folder, an agent in a linked
# worktree on no branch); the push
# of what an agent built in such a worktree, refused there on no branch and once put on a branch,
# and not refused from a worktree made again at the same path; and the picker as backup to the page
# (#4195): asked for the page, the guard reads the real session's tools, and with no publish of
# the page come back it takes only the picker that says the page was not shown, and records his
# answer there as given in the picker.
#
# What it cannot prove, each being outside a headless session: a publish of the page, which needs
# an account and opens a browser (the mod's own tests hold the page check); the turn end hold, which holds only
# with somebody at the prompt (its recorded run is payload/mods/bigger-is-better/tests/
# live-run-4181.txt); the exemption line on a real screen and over Remote Control; and a session
# asleep, which needs scope modes' place record (the mod's own tests hold that one). A hook Claude
# Code cut is not reached either: with git slowed, the guard's own limit on a program ends the
# judgment first and the call is let through with the failure said, which is the proof kept here,
# and tests/test-mod-guard-catch.sh with the mod's own tests hold the cut hook's refusal.
#
# It says SUITE-PART-UNMEASURED, never a pass, when it cannot measure: no claude, python3, node or
# git, a home folder under a system temp folder, or a session that does not finish within its
# deadline. BIB_PROOFS_CLAUDE, else MODS_CLAUDE, names the claude to run, and one named that is not
# there fails; with neither it is the one on PATH. BIB_PROOFS_REAL_ENGINE=0 skips.
# BIB_PROOFS_MOD names another copy of the guard to prove, which is how the suite is seen to fail:
# given the guard as it was before it refused, the first proof fails. BIB_PROOFS_SHOW=1 prints
# what every call of every session was answered. Proof names as arguments run only those, and a
# name that is no proof's fails the run with no proof run.
#
# When it runs: the proofs are real sessions that cost usage and time, so only when the change
# touches a file they exercise, by the rule in tests/bigger-is-better-proofs-touched.sh. The change is what differs between this
# checkout and where its branch left origin/main, and on main itself the head commit. When none of
# it is the guard's, the suite starts nothing and says so in one SUITE-PART-UNMEASURED line with
# the reason, which the runner counts as a part not measured and never as a pass. It runs wherever
# that cannot be told, and whenever it is asked for: with BIB_PROOFS_ALWAYS=1, with a proof named,
# or with BIB_PROOFS_MOD. A run skipped by that rule says so in the words CADENCE_MARK holds in
# tools/ci-unmeasured-summary.sh, which leaves such a part out of its comparison with main's last
# run: a skip by design is no loss of coverage, and no other unmeasured part uses those words.
#
# BIB_PROOFS_MUST_MEASURE=1 makes whatever could not be measured a failure, the whole run or one
# proof. The daily run on the newest Claude Code sets it: that run is the one place the proofs
# meet a release nobody pinned, and a run there that measured nothing would otherwise pass.
#
# A failing check prints the guard's own records under its line, always. BIB_PROOFS_KEEP_FAILED
# names a folder where each proof that failed or could not be measured is also kept whole, under
# claude-code-<version>/<proof>, less every file holding a secret (#5079). The daily run sets it and
# uploads that folder when it fails.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
. "$ROOT/payload/hooks/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

pass=0
fail=0
finish() { printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"; [ "$fail" -eq 0 ]; exit $?; }
unmeasured() {
  if [ "${BIB_PROOFS_MUST_MEASURE:-}" = 1 ]; then
    echo "FAIL: the bigger is better guard's refusing paths were measured on the real Claude Code, which this run requires (BIB_PROOFS_MUST_MEASURE=1): $1"
    fail=$((fail + 1))
    finish
  fi
  echo "SUITE-PART-UNMEASURED the bigger is better guard's refusing paths on the real Claude Code: $1"
  finish
}

[ "${BIB_PROOFS_REAL_ENGINE:-}" = 0 ] && unmeasured "switched off by BIB_PROOFS_REAL_ENGINE=0"

. "$DIR/bigger-is-better-proofs-touched.sh" || {
  echo "FAIL: $(basename "$0"): bigger-is-better-proofs-touched.sh is missing, so it cannot be told whether this change touches the guard."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
if [ "${BIB_PROOFS_ALWAYS:-}" = 1 ] || [ "$#" -gt 0 ] || [ -n "${BIB_PROOFS_MOD:-}" ]; then
  echo "Running the proofs because this run asked for them (BIB_PROOFS_ALWAYS=1, a proof named, or BIB_PROOFS_MOD)."
else
  proofs_touched "$ROOT"
  case $? in
    1) unmeasured "not run by its cadence rule, since $PROOFS_TOUCHED_WHY. BIB_PROOFS_ALWAYS=1 runs them anyway." ;;
    *) echo "Running the proofs: $PROOFS_TOUCHED_WHY." ;;
  esac
fi

if [ -n "${BIB_PROOFS_CLAUDE:-}${MODS_CLAUDE:-}" ]; then
  CLAUDE_BIN="${BIB_PROOFS_CLAUDE:-$MODS_CLAUDE}"
  if [ ! -x "$CLAUDE_BIN" ]; then
    echo "FAIL: the claude this run was given to prove the guard with is there ($CLAUDE_BIN is not an executable file)"
    fail=1
    finish
  fi
else
  CLAUDE_BIN="$(command -v claude || true)"
  [ -n "$CLAUDE_BIN" ] && [ -x "$CLAUDE_BIN" ] || unmeasured "there is no claude command to run the engine with"
fi
for needed in python3 node git; do
  command -v "$needed" >/dev/null 2>&1 || unmeasured "there is no $needed"
done
VERSION="$("$CLAUDE_BIN" --version 2>/dev/null)"
VERSION="${VERSION%% *}"
MOD="${BIB_PROOFS_MOD:-$ROOT/payload/mods/bigger-is-better}"
[ -f "$MOD/hooks/register.ts" ] || { echo "FAIL: the guard to prove is at $MOD (it holds no hooks/register.ts)"; fail=1; finish; }

# The guard's own rule for a system temp folder (hooks/watcher.ts TEMP), which the proofs' own
# repositories must stand outside.
in_temp() { local re='^(/private)?/(tmp|var/tmp|var/folders/[^/]+/[^/]+/T)(/|$)'; [[ $1 =~ $re ]]; }
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/claude-config"
in_temp "$CACHE" && unmeasured "$CACHE is under a system temp folder, where the guard refuses no change"
mkdir -p "$CACHE" || unmeasured "$CACHE could not be made"
WORK="$(mktemp -d "$CACHE/bigger-is-better-proofs.XXXXXX")" || unmeasured "no folder could be made under $CACHE"
TEMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-proofs.XXXXXX")"
for made in "$WORK" "$TEMP"; do
  case "${made%/}" in
    ''|/|"${HOME%/}"|"${CACHE%/}") echo "FAIL: refusing to run: a throwaway directory came back as '$made'."; fail=1; finish ;;
  esac
done
MODEL_PID=""
cleanup() {
  if [ -n "$MODEL_PID" ]; then { kill "$MODEL_PID"; wait "$MODEL_PID"; } 2>/dev/null; fi
  if [ "${BIB_PROOFS_KEEP:-}" = 1 ]; then echo "kept: $WORK and $TEMP"; else rm -rf "$WORK" "$TEMP"; fi
}
trap cleanup EXIT

# Copies, so the types the engine lays into a loaded mod's folder never land in the checkout.
mkdir -p "$TEMP/mods"
for m in $PROOFS_MODS; do
  cp -R "$ROOT/payload/mods/$m" "$TEMP/mods/$m" || unmeasured "payload/mods/$m could not be copied to $TEMP"
done
cp -R "$MOD" "$TEMP/mods/bigger-is-better" || unmeasured "$MOD could not be copied to $TEMP"

# The offer every proof makes is the mod's own fixture of two versions, never a copy of it.
node --experimental-strip-types --no-warnings -e "import(process.argv[1]).then(m => console.log(JSON.stringify(m.TWO)))" \
  "$ROOT/payload/mods/bigger-is-better/tests/fixtures.ts" >"$TEMP/offer.json" 2>"$TEMP/offer.err" \
  || { echo "FAIL: the offer of two versions was read from the mod's fixtures ($(tr '\n' ' ' <"$TEMP/offer.err" | cut -c1-300))"; fail=1; finish; }

# A name that is no proof's must fail the run by name: skipped, a run asked for one misspelled
# proof would run nothing and report nothing failing. Given no claude and no model, so a script
# that went on to the named proof beside it would fail that proof and not start a session.
mkdir -p "$WORK/unknown-name"
unknown_out="$(python3 "$DIR/bigger-is-better-proofs.py" "$WORK/unknown-name" "$TEMP/mods" "$TEMP/no-claude" 0 "$HANG_S" "$TEMP/offer.json" off-switch no-such-proof 2>&1)"
unknown_rc=$?
if [ "$unknown_rc" -ne 0 ] && [ "$(grep -c '^FAIL: ' <<<"$unknown_out")" = 1 ] && grep -q '^FAIL: .*no-such-proof' <<<"$unknown_out" \
  && ! grep -q '^FAIL: .*off-switch: ' <<<"$unknown_out" && ! grep -qE '^(ok|UNMEASURED): ' <<<"$unknown_out" && grep -qx 'PROOFS passed=0 failed=1' <<<"$unknown_out"; then
  pass=$((pass + 1))
  echo "ok: a proof name that matches no proof fails the run by name, and no proof runs"
else
  fail=$((fail + 1))
  echo "FAIL: a proof name that matches no proof fails the run by name, and no proof runs (exit $unknown_rc: $(tr '\n' ' ' <<<"$unknown_out" | cut -c1-400))"
fi

# An unrelated repository this run's git variables name, as a push hook's name the caller's to
# every child it starts. A session handed them would run its git there, not in its own fixture.
decoy_git() { env -i HOME="$TEMP/decoy-home" PATH="$PATH" GIT_CONFIG_NOSYSTEM=1 git -C "$TEMP/decoy" -c user.name=proof -c user.email=proof@example.com "$@"; }
decoy_state() { decoy_git rev-parse HEAD && decoy_git for-each-ref && decoy_git worktree list --porcelain && decoy_git status --porcelain && ls -A "$TEMP/decoy" "$TEMP/decoy/.git"; }
mkdir -p "$TEMP/decoy" "$TEMP/decoy-home"
{ decoy_git init -q -b main && echo "not the proofs' own" >"$TEMP/decoy/unrelated.txt" && decoy_git add unrelated.txt && decoy_git commit -q -m unrelated; } >"$TEMP/decoy.err" 2>&1 \
  || unmeasured "the unrelated repository could not be made ($(tr '\n' ' ' <"$TEMP/decoy.err" | cut -c1-300))"
decoy_before="$(decoy_state 2>&1)" || unmeasured "the unrelated repository could not be read ($(tr '\n' ' ' <<<"$decoy_before" | cut -c1-300))"

# The environment a session is given holds none of the caller's git variables, read from the
# script's own builder with them set as this run sets them below. The program is read outside the
# substitution, which bash 3.2 cannot parse around a here document holding a quote (#1690).
IFS= read -r -d '' env_prog <<'PY' || true
import importlib.util
import sys
sys.argv = sys.argv[1:]
spec = importlib.util.spec_from_file_location('proofs', sys.argv[0])
proofs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(proofs)
given = proofs.session_env('/scratch/home', ('mod-kit',), {'PATH': '/proof/bin'})
print('git variables handed on: ' + (', '.join(sorted(k for k in given if k.startswith('GIT_'))) or 'none'))
print('HOME=' + given.get('HOME', '') + ' PATH=' + given.get('PATH', ''))
PY
env_out="$(GIT_DIR="$TEMP/decoy/.git" GIT_INDEX_FILE="$TEMP/decoy/.git/index" GIT_WORK_TREE="$TEMP/decoy" GIT_AUTHOR_NAME=caller \
  python3 -c "$env_prog" "$DIR/bigger-is-better-proofs.py" "$WORK/unknown-name" "$TEMP/mods" "$TEMP/no-claude" 0 "$HANG_S" "$TEMP/offer.json" 2>&1 </dev/null)"
if [ "$env_out" = "git variables handed on: none
HOME=/scratch/home PATH=/proof/bin" ]; then
  pass=$((pass + 1))
  echo "ok: a session is handed none of the caller's git variables, and keeps its own home and the proof's own PATH"
else
  fail=$((fail + 1))
  echo "FAIL: a session is handed none of the caller's git variables, and keeps its own home and the proof's own PATH ($(tr '\n' ' ' <<<"$env_out" | tail -c 400))"
fi

# A fixture's commits are dated by the runner's clock, the one its sessions inherit, never by the
# clock its git reads: the fixture's git runs with a bare environment, so under a shifted clock
# (FAKETIME, #5183) git alone reads the real date and a branch committed to today reads as a year
# old to the guard. The runner's clock is moved here both ways, the shifted night's two moves.
IFS= read -r -d '' clock_prog <<'PY' || true
import importlib.util
import sys
import time as real
sys.argv = sys.argv[1:]
spec = importlib.util.spec_from_file_location('proofs', sys.argv[0])
proofs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(proofs)


class Moved:
    def __init__(self, by):
        self.by = by

    def __getattr__(self, name):
        return getattr(real, name)

    def time(self):
        return real.time() + self.by


for name, by in (('ahead', 365 * 86400), ('behind', -86400)):
    proofs.time = Moved(by)
    f = proofs.Fixture('clock-' + name, mods=())
    want = int(real.time() + by)
    got = [int(v) for v in f.git('log', '-1', '--format=%at %ct').split()]
    print(name + ' ' + ('dated by the runner' if all(abs(v - want) <= 60 for v in got) else f'off by {got[0] - want}s, {got[1] - want}s'))
PY
clock_out="$(python3 -c "$clock_prog" "$DIR/bigger-is-better-proofs.py" "$WORK/clock" "$TEMP/mods" "$TEMP/no-claude" 0 "$HANG_S" "$TEMP/offer.json" 2>&1 </dev/null)"
if [ "$clock_out" = "ahead dated by the runner
behind dated by the runner" ]; then
  pass=$((pass + 1))
  echo "ok: a fixture's commits are dated by the runner's clock, a year ahead and a day behind, whatever clock its git reads"
else
  fail=$((fail + 1))
  echo "FAIL: a fixture's commits are dated by the runner's clock, a year ahead and a day behind, whatever clock its git reads ($(tr '\n' ' ' <<<"$clock_out" | tail -c 400))"
fi

# A proof made to fail, with no session, through the script's own runner (#5079): under its FAIL
# line it prints the guard's records and every lock left in the session's folder, and with
# BIB_PROOFS_KEEP_FAILED it keeps that whole folder there, with a list of everything it held, less
# every file holding a secret, which is named as left out and never shown. A proof that passes is
# kept nowhere.
IFS= read -r -d '' fail_prog <<'PY' || true
import importlib.util
import os
import sys
sys.argv = sys.argv[1:]
spec = importlib.util.spec_from_file_location('proofs', sys.argv[0])
proofs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(proofs)


def put(path, body):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        f.write(body)


def made_to_fail():
    f = proofs.Fixture('made-to-fail')
    guard = os.path.join(f.home, '.claude-bigger-is-better')
    put(os.path.join(guard, 'decisions.jsonl'), '{"kind":"offered","offer":"o-5079"}\n')
    put(os.path.join(guard, 'errors.jsonl'), '{"kind":"error","doing":"record the choice on o-5079","error":"lock held in the proof made to fail"}\n')
    os.makedirs(os.path.join(guard, 'held-5079.json.lock'))
    put(os.path.join(f.dir, 'two.jsonl'), '{"type":"result"}\n')
    put(os.path.join(f.dir, 'two.debug.log'), 'debug of the proof made to fail\n')
    put(os.path.join(f.home, 'leaky.txt'), 'held: ' + os.environ['PROOF_FAKE_TOKEN'] + '\n')
    put(os.path.join(f.home, 'shaped.txt'), 'gh' + 'p_' + 'a1' * 18 + '\n')
    put(os.path.join(f.home, '.claude', '.credentials.json'), '{}\n')
    proofs.check('a proof made to fail: its check fails', False, 'on purpose')


def made_to_pass():
    proofs.Fixture('made-to-pass')
    proofs.check('a proof made to pass: its check passes', True)


def made_unreadable():
    f = proofs.Fixture('made-unreadable')
    guard = os.path.join(f.home, '.claude-bigger-is-better')
    sealed = [os.path.join(guard, 'decisions.jsonl'), os.path.join(f.home, 'sealed.txt')]
    for path in sealed:
        put(path, '{"kind":"offered"}\n')
        os.chmod(path, 0)
    if any(os.access(path, os.R_OK) for path in sealed):
        print('UNREADABLE-NOT-MADE', flush=True)
    proofs.check('a proof made unreadable: its check fails', False, 'on purpose')


proofs.run_proof(made_to_fail, 'made-to-fail')
proofs.run_proof(made_unreadable, 'made-unreadable')
proofs.run_proof(made_to_pass, 'made-to-pass')
PY
KEPT="$TEMP/kept-failing"
# Made at run time from parts, so no file holds a value the secret scan reads as a real one.
planted="proof-fake-$(printf '%s' 5079)-never-kept-$$"
fail_out="$(PROOF_FAKE_TOKEN="$planted" BIB_PROOFS_KEEP_FAILED="$KEPT" \
  python3 -c "$fail_prog" "$DIR/bigger-is-better-proofs.py" "$WORK/made-to-fail-run" "$TEMP/mods" "$TEMP/no-claude" 0 "$HANG_S" "$TEMP/offer.json" 2>&1 </dev/null)"
under="$(awk '/^FAIL: a proof made to fail: its check fails/ { on = 1; next } on && /^(ok|FAIL): / { on = 0 } on' <<<"$fail_out")"
shown_miss=""
for want in 'decisions.jsonl' '"offer":"o-5079"' 'errors.jsonl' 'lock held in the proof made to fail' 'events.jsonl was not written' \
  'held-5079.json.lock'; do
  grep -qF -- "$want" <<<"$under" || shown_miss="$shown_miss [$want]"
done
if [ -z "$shown_miss" ] && ! grep -qE '^(ok|FAIL|UNMEASURED|PROOFS)' <<<"$under"; then
  pass=$((pass + 1))
  echo "ok: a proof made to fail prints, under its FAIL line, the guard's records, the one it never wrote, and every lock left in its folder"
else
  fail=$((fail + 1))
  echo "FAIL: a proof made to fail prints, under its FAIL line, the guard's records, the one it never wrote, and every lock left in its folder (missing$shown_miss in: $(tr '\n' ' ' <<<"$fail_out" | cut -c1-600))"
fi
K="$KEPT/made-to-fail/made-to-fail"
kept_miss=""
for want in two.jsonl two.debug.log home/.claude-bigger-is-better/decisions.jsonl home/.claude-bigger-is-better/errors.jsonl \
  repo/app.txt; do
  [ -f "$K/$want" ] || kept_miss="$kept_miss [$want]"
done
# An empty folder, such as a lock left behind, may not survive the upload, so the list names it.
grep -qF 'made-to-fail/home/.claude-bigger-is-better/held-5079.json.lock/' "$KEPT/made-to-fail/FILES.txt" 2>/dev/null \
  || kept_miss="$kept_miss [FILES.txt does not list the lock folder]"
for gone in home/leaky.txt home/shaped.txt home/.claude/.credentials.json; do
  [ -e "$K/$gone" ] && kept_miss="$kept_miss [kept $gone]"
  grep -qF "made-to-fail/$gone" "$KEPT/made-to-fail/LEFT-OUT.txt" 2>/dev/null || kept_miss="$kept_miss [$gone not named as left out]"
done
grep -rqF -- "$planted" "$KEPT" 2>/dev/null && kept_miss="$kept_miss [the secret's value is in what was kept]"
grep -qF -- "$planted" <<<"$fail_out" && kept_miss="$kept_miss [the secret's value is in the log]"
[ -e "$KEPT/made-to-pass" ] && kept_miss="$kept_miss [a proof that passed was kept]"
grep -qF "kept for this failure: $KEPT/made-to-fail" <<<"$fail_out" || kept_miss="$kept_miss [the log does not say where it was kept]"
if [ -z "$kept_miss" ]; then
  pass=$((pass + 1))
  echo "ok: a proof made to fail is kept whole in BIB_PROOFS_KEEP_FAILED, less each file holding a secret, which is named as left out; a passing one is not kept"
else
  fail=$((fail + 1))
  echo "FAIL: a proof made to fail is kept whole in BIB_PROOFS_KEEP_FAILED, less each file holding a secret, which is named as left out; a passing one is not kept (${kept_miss# })"
fi
# A file that cannot be read stops nothing: its record is said to be unreadable, it is never kept,
# since it could not be checked for a secret, and the proofs after it still run.
if grep -qx UNREADABLE-NOT-MADE <<<"$fail_out"; then
  echo "SUITE-PART-UNMEASURED a file that cannot be read stops no proof: this user reads a file with no permissions (running as root?)"
else
  unread_miss=""
  under="$(awk '/^FAIL: a proof made unreadable: its check fails/ { on = 1; next } on && /^(ok|FAIL): / { on = 0 } on' <<<"$fail_out")"
  grep -qF 'decisions.jsonl could not be read' <<<"$under" || unread_miss="$unread_miss [the record is not said to be unreadable]"
  for gone in home/.claude-bigger-is-better/decisions.jsonl home/sealed.txt; do
    [ -e "$KEPT/made-unreadable/made-unreadable/$gone" ] && unread_miss="$unread_miss [kept $gone]"
    grep -qF "made-unreadable/$gone: could not be read" "$KEPT/made-unreadable/LEFT-OUT.txt" 2>/dev/null || unread_miss="$unread_miss [$gone not named as unreadable]"
  done
  grep -q '^ok: a proof made to pass: its check passes' <<<"$fail_out" || unread_miss="$unread_miss [the proof after it did not run]"
  grep -q 'Traceback' <<<"$fail_out" && unread_miss="$unread_miss [the script crashed]"
  if [ -z "$unread_miss" ]; then
    pass=$((pass + 1))
    echo "ok: a file that cannot be read is said to be unreadable, never kept, and the proofs after it still run"
  else
    fail=$((fail + 1))
    echo "FAIL: a file that cannot be read is said to be unreadable, never kept, and the proofs after it still run (${unread_miss# } in: $(tr '\n' ' ' <<<"$fail_out" | tail -c 500))"
  fi
fi
named_pass=$pass
named_fail=$fail

python3 "$DIR/sleep-real-engine-model.py" "$TEMP/model.port" "$TEMP/model.log" &
MODEL_PID=$!
hang_wait '[ -s "$TEMP/model.port" ]'
[ -s "$TEMP/model.port" ] || unmeasured "the stand in model did not start within ${HANG_S}s"

echo "Proving on Claude Code $VERSION: one headless session a proof, a stand in model and a ${HANG_S}s deadline each."
unmeasured_fail=0
# Read whole before the loop, so the script is a child this shell waits for (#2040).
proofs_out="$(GIT_DIR="$TEMP/decoy/.git" GIT_INDEX_FILE="$TEMP/decoy/.git/index" GIT_WORK_TREE="$TEMP/decoy" BIB_PROOFS_TEMP="$TEMP/repositories" \
  BIB_PROOFS_KEEP_FAILED="${BIB_PROOFS_KEEP_FAILED:+$BIB_PROOFS_KEEP_FAILED/claude-code-$VERSION}" \
  python3 "$DIR/bigger-is-better-proofs.py" "$WORK" "$TEMP/mods" "$CLAUDE_BIN" "$(cat "$TEMP/model.port")" "$HANG_S" "$TEMP/offer.json" "$@" 2>&1)"
while IFS= read -r line; do
  case "$line" in
    '') ;;
    'ok: '*) pass=$((pass + 1)); echo "$line" ;;
    'FAIL: '*) fail=$((fail + 1)); echo "$line" ;;
    'UNMEASURED: '*)
      if [ "${BIB_PROOFS_MUST_MEASURE:-}" = 1 ]; then
        unmeasured_fail=$((unmeasured_fail + 1))
        echo "FAIL: ${line#UNMEASURED: } was measured on Claude Code $VERSION, which this run requires (BIB_PROOFS_MUST_MEASURE=1)"
      else
        echo "SUITE-PART-UNMEASURED ${line#UNMEASURED: } on Claude Code $VERSION"
      fi ;;
    'PROOFS '*) counted="$line" ;;
    *) echo "$line" ;;
  esac
done <<EOF
$proofs_out
EOF
# A run the script did not finish printed no count: said as a failure, never as nothing failing.
if [ "${counted:-}" != "PROOFS passed=$((pass - named_pass)) failed=$((fail - named_fail))" ]; then
  echo "FAIL: the proofs ran to their end (the script counted '${counted:-nothing}', and this suite read $((pass - named_pass)) passed and $((fail - named_fail)) failed)"
  fail=$((fail + 1))
fi
# Added after the script's own count is checked, since that count holds no proof it could not measure.
fail=$((fail + unmeasured_fail))
decoy_after="$(decoy_state 2>&1)"
if [ "$decoy_after" = "$decoy_before" ]; then
  pass=$((pass + 1))
  echo "ok: the unrelated repository this run's git variables named is as it was made"
else
  fail=$((fail + 1))
  echo "FAIL: the unrelated repository this run's git variables named is as it was made (before: $(tr '\n' ' ' <<<"$decoy_before" | cut -c1-300) after: $(tr '\n' ' ' <<<"$decoy_after" | cut -c1-300))"
fi
finish
