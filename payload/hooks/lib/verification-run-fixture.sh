#!/usr/bin/env bash
#
# verification-run-fixture.sh: the pull request, the stand in gh and the receipts a suite runs
# require-verification-run.sh against.
#
# Sourced by test suites only. No hook uses it. Built here once for the suites that run that
# gate, test-require-verification-run.sh and test-merge-override-scope.sh, since two copies
# would drift into two fixtures.
#
# The suite sets three things before it sources this: WORK, a throwaway folder it removes itself,
# SCRIPTS, the verification-guides skill's scripts folder, and HOOK, the gate's file. Sourcing
# writes the stand in gh to $WORK/bin/gh and the fixture writer to $WORK/fixture.py, and defines:
#
#   HEAD, OLD, BASE    the commits the fixtures name: the head, an older head, and the base
#   setup SPEC         builds one case from a JSON spec (the keys fixture.py reads) and sets FAKE,
#                      the stand in gh's answers, HOME_V, the receipts' home, and REPO, the checkout
#   payload CMD CWD [EXTRA]   prints a hook payload for CMD run in CWD
#   run_hook CMD       runs the gate on CMD in REPO against that case, printing what it prints
#
# Sourcing also exports VR_CLOCK as $WORK/clock-still, a clock that always reads 0, so every run of
# the gate in a suite that sources this, through run_hook or by hand, times its read budget on a
# clock no load can move. A case that spends the budget on purpose names its own clock; one run with
# VR_CLOCK="" is the gate on its real clock.
HEAD="1111111111111111111111111111111111111111"
OLD="2222222222222222222222222222222222222222"
BASE="3333333333333333333333333333333333333333"

printf '#!/usr/bin/env bash\necho 0\n' > "$WORK/clock-still"
chmod +x "$WORK/clock-still"
export VR_CLOCK="$WORK/clock-still"

# The fake gh. Each answer is a file in $FAKE; a <name>.fail file makes that read fail with its text
# on stderr, and a <name>.flaky file fails it once with its text and then answers.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE/log"
answer(){  # $1 = name
  if [ -f "$FAKE/$1.flaky" ]; then cat "$FAKE/$1.flaky" >&2; rm -f "$FAKE/$1.flaky"; exit 1; fi
  if [ -f "$FAKE/$1.fail" ]; then cat "$FAKE/$1.fail" >&2; exit 1; fi
  if [ -f "$FAKE/$1" ]; then cat "$FAKE/$1"; exit 0; fi
  echo 'gh: Not Found (HTTP 404)' >&2; exit 1
}
case "$*" in
  *"auth status"*) printf 'Logged in to github.com account danwright32 (keyring)\n' ;;
  *"auth token -u "*) printf 'tok\n' ;;
  *"pr view"*) answer view.json ;;
  # The reads of file modes (#3574), their document and variables on the command line (#5317). Each
  # call's words are kept as one JSON line in modes.calls, so a case can read what was sent, and
  # each is answered with the mode modes.map.json gives each commit it names, for each path it names.
  "api graphql "*)
    python3 -c 'import json, sys; sys.stdout.reconfigure(errors="replace"); print(json.dumps(sys.argv[1:]))' "$@" >> "$FAKE/modes.calls"
    [ -f "$FAKE/modes.json.fail" ] && { cat "$FAKE/modes.json.fail" >&2; exit 1; }
    exec python3 -c '
import json, sys
sys.stdout.reconfigure(errors="replace")
args, table = sys.argv[2:], json.load(open(sys.argv[1], encoding="utf-8", errors="replace"))
words = dict(args[i + 1].split("=", 1) for i in range(len(args) - 1) if args[i] == "-f")
paths = [words["p%d" % j] for j in range(len(words)) if "p%d" % j in words]
print(json.dumps({"data": {"repository": {k: dict({"oid": c}, **{"f%d" % j: {"path": p, "mode": table[c], "type": "blob"}
    for j, p in enumerate(paths)}) for k, c in words.items() if k[:1] == "c" and k[1:].isdigit()}}}))
' "$FAKE/modes.map.json" "$@" ;;
  # The pull request's own copy, read at its head only when its list of files names it (#5263).
  *"contents/.claude/verification/areas.json?ref=1111111111111111111111111111111111111111"*) answer areas-head.json ;;
  *"contents/.claude/verification/areas.json"*) answer areas.json ;;
  *"contents/.claude/verification/guides/invoices.md?ref=1111111111111111111111111111111111111111"*) answer guide-invoices.head.md ;;
  *"contents/.claude/verification/guides/invoices.md"*) answer guide-invoices.md ;;
  *"contents/.claude/verification/guides/clients.md"*) answer guide-clients.md ;;
  # The repository's closed pull requests, read by the count of the merges no hook saw (#5284).
  *"/pulls?state=closed"*) answer closed.json ;;
  *"/files"*) answer files.json ;;
  *"/comments"*) answer comments.json ;;
  *"/compare/"*)
    # A compare of two commits a case names has its own answer (#3574); any other gets the one.
    pair='/compare/([0-9a-f]{40}\.\.\.[0-9a-f]{40})'
    if [[ "$*" =~ $pair ]] && ls "$FAKE/compare-${BASH_REMATCH[1]}.json"* >/dev/null 2>&1; then
      answer "compare-${BASH_REMATCH[1]}.json"
    else answer compare.json; fi ;;
  *"/contents/pr-"*) answer listing.json ;;
  *" repos/acme/widget") answer repo.json ;;
  *) echo "fake gh: no answer for: $*" >&2; exit 1 ;;
esac
SH
chmod +x "$WORK/bin/gh"

# The fixtures are written by Python through verification.py's own constants, so a record or a
# receipt here has the shape the real writers give it.
cat > "$WORK/fixture.py" <<'PY'
import json, os, sys
sys.dont_write_bytecode = True  # verification.py is carried by the sync: leave no cache beside it (#2919)
sys.path.insert(0, os.environ["SCRIPTS"])
import verification as v
fake, home, spec = sys.argv[1], sys.argv[2], json.loads(sys.argv[3])
HEAD, OLD, BASE = "1" * 40, "2" * 40, "3" * 40
GUIDE = ("# Invoices\n\n## Roles\nOwner.\n\n## Reach\n/invoices\n\n## State setup\nDemo.\n\n## Checks\n"
         "- [C1] The list shows every sent invoice.\n- [C2] Opening an invoice shows its total.\n"
         "- [C3] A draft can be sent.\n\n## Known traps\nNone.\n")
CHECKS = [("C1", "The list shows every sent invoice."), ("C2", "Opening an invoice shows its total."),
          ("C3", "A draft can be sent.")]
def w(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "w", encoding="utf-8", errors="replace").write(text)
mode = spec.get("mode", "block")
areas = {"schema": "verification-areas/1", "mode": mode, "url": "http://127.0.0.1:4173",
         "commands": {"serve": "x", "ready": "true", "stop": "true", "drive": "x"},
         "areas": [{"name": "invoices", "guide": ".claude/verification/guides/invoices.md", "owns": ["src/invoices/**"]},
                   {"name": "clients", "guide": ".claude/verification/guides/clients.md", "owns": ["src/clients/**"]}],
         "exempt": [{"glob": "docs/**", "why": "documentation only"}]}
if spec.get("screens"):
    # The pictures check (#2516): invoices declares one screen, shot with a seed declared made up.
    areas["seeds"] = {"demo": {"synthetic": True, "why": "made up invoices from the fixture seed"}}
    areas["areas"][0]["screens"] = [{"name": "list", "path": "/invoices", "seed": "demo"}]
    if spec.get("shots_mode"):
        areas["screenshots"] = {"mode": spec["shots_mode"]}
if "head_owns" in spec or "head_exempt" in spec:
    # The pull request changes areas.json (#5263): its head's copy adds these patterns to the owns
    # of areas the base has, and these exemptions. The base exempts the rules themselves.
    areas["exempt"].append({"glob": ".claude/**", "why": "the verification rules themselves"})
    head_areas = json.loads(json.dumps(areas))
    for a in head_areas["areas"]:
        a["owns"] += spec.get("head_owns", {}).get(a["name"], [])
    head_areas["exempt"] += [{"glob": g, "why": "nothing to check"} for g in spec.get("head_exempt", [])]
    w(os.path.join(fake, "areas-head.json"), json.dumps(head_areas))
if spec.get("areas") != "absent":
    w(os.path.join(fake, "areas.json"), spec.get("areas_text") or json.dumps(areas))
w(os.path.join(fake, "guide-invoices.md"), GUIDE)
pr = spec.get("pr", 7)
# The file the pull request changes, which a case may name to try a path of its own. "path_letters"
# names one of that many letters, built here because a spec that long is past what one command line
# argument may hold on Linux.
PATH = ("src/invoices/%s.ts" % ("a" * spec["path_letters"])) if "path_letters" in spec else spec.get("path", "src/invoices/list.ts")
w(os.path.join(fake, "view.json"), json.dumps({
    "number": pr, "url": "https://github.com/acme/widget/pull/%d" % pr, "headRefOid": HEAD, "baseRefOid": BASE,
    "baseRefName": "main", "body": "Fixes it.", "changedFiles": len(spec.get("files", [PATH]))}))
# A file named under "added" is one the pull request itself adds, as GitHub's list marks it.
w(os.path.join(fake, "files.json"), json.dumps([
    dict({"filename": f}, **({"status": "added"} if f in spec.get("added", []) else {}))
    for f in spec.get("files", [PATH])]))
sha = OLD if spec.get("older") else HEAD
rid = "20261022T230000Z-%s-a1b2c3" % sha[:7]
rec = {"schema": "verification-run/1", "area": "invoices", "head_sha": sha, "receipt_id": rid,
       "machine": spec.get("record_machine") or v.machine_name(), "runner_agent_id": "agent-abc123",
       "checks": [dict({"id": c, "text": t, "result": "fail" if c in spec.get("fail", []) else "pass", "note": "seen"},
                       **({"blame": "code"} if c in spec.get("fail", []) else {})) for c, t in CHECKS],
       "done_when": [], "screenshots": [], "guide_edits": []}
if spec.get("rewrites"):
    texts = dict(CHECKS)
    rec["guide_from"] = BASE
    rec["proposed"] = [{"id": c, "old": texts[c], "new": new, "result": "pass", "note": "seen"} for c, new in spec["rewrites"].items()]
    w(os.path.join(fake, "guide-invoices.head.md"), GUIDE.replace(texts["C1"], spec.get("head_wording", spec["rewrites"].get("C1", texts["C1"]))))
body = "## Verification run\n```verification-run\n%s\n```\n" % json.dumps(rec, indent=2)
w(os.path.join(fake, "comments.json"), json.dumps([{"body": "LGTM"}] + ([] if spec.get("no_record") else [{"body": body}])))
w(os.path.join(fake, "compare.json"), json.dumps({"status": "ahead", "files": [{"filename": f} for f in spec.get("since", [])]}))
if spec.get("merged"):
    # main was merged into the branch after the record, and main changed the file the pull request
    # changes (#3574). The four versions of the file, and every patch derived from them: "clean"
    # leaves the pull request's own line as the run saw it, "own" changes it as well.
    import difflib
    MB_THEN, MB_NOW = "4" * 40, "5" * 40
    def entry(old, new):
        text = "\n".join(list(difflib.unified_diff(old, new, lineterm="", n=3))[2:])
        marks = [line[0] for line in text.split("\n")]
        return [{"filename": PATH, "status": "modified", "additions": marks.count("+"),
                 "deletions": marks.count("-"), "patch": text}]
    def own(rows, value):
        return ["const row20 = %d;" % value if r == "const row20 = 20;" else r for r in rows]
    then = ["const row%d = %d;" % (i, i) for i in range(1, 31)]
    now = ["import a;"] + then
    at_record, at_head = own(then, 2000), own(now, 2000 if spec["merged"] == "clean" else 2001)
    # Files the head's list does not name that changed since the record (#3838): "gone" ones the
    # pull request changed when the run was made, "mains" ones main alone changed and was merged in.
    gone, mains = ([{"filename": p, "status": "modified"} for p in spec.get(k, [])] for k in ("gone", "mains"))
    w(os.path.join(fake, "compare.json"), json.dumps({
        "status": "ahead", "total_commits": 2,
        "commits": [{"sha": MB_NOW, "parents": [{"sha": MB_THEN}]}, {"sha": HEAD, "parents": [{"sha": OLD}, {"sha": MB_NOW}]}],
        "files": entry(at_record, at_head) + gone + mains}))
    for a, b, status, mb, old, new, more in ((BASE, OLD, "diverged", MB_THEN, then, at_record, gone),
                                             (BASE, HEAD, "ahead", MB_NOW, now, at_head, []),
                                             (MB_THEN, MB_NOW, "ahead", MB_THEN, then, now, mains)):
        w(os.path.join(fake, "compare-%s...%s.json" % (a, b)), json.dumps({
            "status": status, "merge_base_commit": {"sha": mb}, "files": entry(old, new) + more}))
    # The file's mode at the four commits compared, as GitHub's GraphQL API answers: main's at the
    # record, the branch's at the record, main's at the head's merge base, the branch's at the head.
    # 33188 is an ordinary file (100644) and 33261 an executable one (100755).
    modes = spec.get("modes", [33188, 33188, 33188, 33188])
    w(os.path.join(fake, "modes.map.json"), json.dumps(dict(zip((MB_THEN, OLD, MB_NOW, HEAD), modes))))
if not spec.get("no_receipt"):
    egress = {"verdict": "unmeasured", "why": "no egress monitor exists"} if spec.get("unmeasured") else {"verdict": "clean", "why": "measured"}
    receipt = json.dumps({
        "schema": "verification-receipt/1", "receipt_id": rid, "machine": v.machine_name(), "head_sha": sha,
        "checkout_sha": sha, "areas": ["invoices"], "stopped_at": "2026-10-22T23:10:00Z", "stopped_by": "stop",
        "build_stamp": sha, "build_stamp_source": "stamp-command", "egress": egress})
    # The run's own record and its log of drive calls, as the runner keeps them where the app it
    # served can write nothing, and the copy of the record it leaves beside the run for a reader.
    # "not_kept" is what a runner from before that folder leaves: the receipt and the log beside the
    # run alone. "rewritten" is a receipt the served app changed to say its egress was clean.
    drives = json.dumps({"area": "invoices", "exit": 0}) + "\n"
    if spec.get("not_kept"):
        w(os.path.join(home, "receipts", rid, "drives.jsonl"), drives)
    else:
        w(os.path.join(home, "kept", rid, "receipt.json"), receipt)
        w(os.path.join(home, "kept", rid, "drives.jsonl"), drives)
    w(os.path.join(home, "receipts", rid, "receipt.json"), json.dumps(dict(
        json.loads(receipt), egress={"verdict": "clean", "why": "measured"})) if spec.get("rewritten") else receipt)
    # The record posted is the one record render wrote (#1572), unless the case edits it afterwards.
    if not spec.get("unrendered") and not spec.get("not_kept"):
        v.remember_rendered(rid, [dict(rec, checks=[dict(c, result="fail") for c in rec["checks"]])] if spec.get("edited") else [rec], home)
if spec.get("block"):
    # A pictures block as screenshots.py publish and render make it, its pictures added in COMMIT.
    import screenshots as s
    COMMIT = "c" * 40
    parsed = v.parse_areas(json.dumps(areas))
    req = s.required_shots(parsed, ["invoices"])
    folder = "pr-%d/%s" % (pr, HEAD)
    base_rid = "20261022T225000Z-3333333-d4e5f6"
    for where in ("kept", "receipts"):
        w(os.path.join(home, where, base_rid, "receipt.json"), json.dumps({
            "schema": "verification-receipt/1", "receipt_id": base_rid, "head_sha": BASE, "areas": ["invoices"]}))
    m = {"schema": s.SCHEMA, "repo": "acme/widget", "pr": pr, "head_sha": HEAD, "base_sha": BASE,
         "head_receipt": rid, "base_receipt": base_rid, "mode": "images", "link": None, "commit": COMMIT,
         "folder": folder, "no_visible_change": False,
         "screens": [{"area": "invoices", "screen": "list", "path": "/invoices", "seed": "demo", "synthetic": True}],
         "shots": [dict(r, sha256="0" * 64, url=s.image_url("acme/widget", COMMIT, folder, r["name"])) for r in req]}
    view = json.load(open(os.path.join(fake, "view.json"), encoding="utf-8", errors="replace"))
    view["body"] = s.render_into_body(m, view["body"], home=home)
    w(os.path.join(fake, "view.json"), json.dumps(view))
    w(os.path.join(fake, "listing.json"), json.dumps([{"name": r["name"], "type": "file"} for r in req]))
    w(os.path.join(fake, "repo.json"), json.dumps({"full_name": "acme/widget", "private": False}))
PY

N=0
setup() {  # $1 = fixture spec JSON ; sets FAKE, HOME_V and REPO for this case
  N=$((N + 1))
  FAKE="$WORK/case$N/fake"; HOME_V="$WORK/case$N/home"; REPO="$WORK/case$N/repo"
  mkdir -p "$FAKE" "$HOME_V" "$REPO"
  ( cd "$REPO" && git init -q && git remote add origin https://github.com/acme/widget.git )
  SCRIPTS="$SCRIPTS" python3 "$WORK/fixture.py" "$FAKE" "$HOME_V" "$1" || echo "  (fixture failed for case $N)"
}

payload() {  # $1 = command, $2 = cwd, $3 = extra JSON fields (with a leading comma) or empty
  python3 -c 'import json,sys; sys.stdout.reconfigure(errors="replace"); print(json.dumps(dict({"tool_input": {"command": sys.argv[1]}, "cwd": sys.argv[2]}, **json.loads(sys.argv[3] or "{}"))))' "$1" "$2" "${3:-}"
}

run_hook() {  # $1 = command ; extra env through the environment of the call
  payload "$1" "$REPO" | ( cd "$REPO" && PATH="$WORK/bin:$PATH" FAKE="$FAKE" VERIFICATION_HOME="$HOME_V" \
    VR_SLEEP="${VR_SLEEP:-true}" bash "$HOOK" )
}
