#!/usr/bin/env python3
"""The merge check's judgment (claude-config#1529): does every area a pull request touches have a
passing verification run at the head being merged?

hooks/require-verification-run.sh gathers a BUNDLE from GitHub and this file judges it. Every
verification format it reads goes through verification.py, the one reader (L370, L655): areas.json
and its ownership buckets, guides, run records, receipts and their drive logs, a PR body's done when
list, and the warn tally. Only GitHub's own answers are read here, as gh prints them.

The bundle is a folder the hook writes:

  view.json                    gh pr view: number, url, headRefOid, baseRefOid, baseRefName, body,
                               changedFiles
  slug                         owner/name
  pin                          "required <sha>" for a merge that must pin its head (gh pr merge, the
                               API routes), "required " for one that pins nothing, "not-required" for
                               a repository's own merge tool, which pins for itself and asks the gates
                               again with the exact pinned command (merge-when-ready.sh does)
  areas.json                   .claude/verification/areas.json as the BASE commit holds it, so a pull
                               request cannot edit what judges it
  areas.head.json | .err       the same file as the pull request's HEAD holds it, read only for a
                               pull request whose list of files names it (#5263). One thing is taken
                               from it: a file the pull request itself adds, which the base gives no
                               bucket, is owned by an area the base already has when this copy puts
                               the file in that area and in no other bucket (_own_added). With no
                               copy, a failed read, or one that does not validate, the base judges
                               alone
  files.json | files.err       the pull request's changed files (gh api --paginate pages), or why
                               GitHub could not be read for them
  comments.json | comments.err its comments, oldest first
  guides/<area>.md | .absent | .err      each touched area's guide at BASE
  compare/<sha>.json | .err    GitHub's compare of an older record's commit with the head (or with
                               the head a screenshots block was rendered at)
  compare/<from>...<to>.json | .err      GitHub's compare of two commits the judge named (#3574): the
                               base commit with an older record's commit and with the head, then the
                               two merge bases those answers name. Asked only when a merge commit
                               came since the record, or may have (GitHub's list of the commits
                               between was cut short), and something calls for them: a file of the
                               record's area that the pull request touches changed since (all
                               three), or a file the pull request's list does not name did (the
                               first alone, #3838). Pictures taken at an older commit ask the same
                               about a file of a pictured area: all three for one the pull request
                               touches, the first alone for one its list does not name (#3838)
  modes.json | modes.err       GitHub's answer to the GraphQL read the judge asks for (#3574): the
                               mode of each file those compares would let a record outlive, at the
                               four commits compared, since a compare shows no change of mode. One
                               read, or several when one would be too long for a command line
                               (_modes_calls), their answers joined into one (_modes_joined)
  repo.json | repo.err        gh api repos/<slug>, read only when a screenshots block links images,
                               for whether the repository is public (#2516)
  shots/<commit>.json | .err   the folder of pictures a screenshots block links, listed at that commit
  allow-no-screenshots         present when the merge command carries ALLOW_NO_SCREENSHOTS=1

CLI: merge_check.py verdict <bundle> [--final]
  Prints {"need": {"guides": [{area, path}], "head_guides" (only when a run at an older commit tried
  wording the pull request proposes, read at the head into head-guides/<area>.md), "compares": [sha], "diffs": [{from, to}], "modes":
  null or {query, variables}, "listings": [{commit, folder}], "repo": true or false}} while the
  bundle lacks something a verdict needs; the hook fetches those (diffs into
  compare/<from>...<to>.json, the modes by the reads modes-calls below prints, their answers joined
  by modes-join into modes.json, listings into shots/<commit>.json, the repository into repo.json)
  and asks again,
  since one answer can call for another, and the last time
  with --final, where anything still missing is GitHub unreadable. {"approval": {"edits": [{area, id,
  old, new, was}]}} asks for Dan's word on checks the pull request rewrites (#5686): the hook writes
  approval.json, {"verdict": covered, refuse or unasked, "reason"}, and asks again. Otherwise the verdict: {"mode", "passed",
  "decision" (allow or refuse), "text", "problems" [{kind, area, message}], "touched_areas",
  "head_sha", "say" (hand the text to the session on an allow), "ownership" {unowned, ambiguous,
  added_owners (path: area, the files the pull request adds and owns itself), head_not_used (why
  its own areas.json was not used, or null), refused (path: the bucket that copy gave a file it
  adds, which owns nothing)}, "screenshots" {mode,
  problems, note, overridden}}. The bundle may also hold allow-no-screenshots. In mode warn the verdict is also
  appended to the warn tally, and the decision is allow for a run that was attempted, whatever it
  found but for check-edit-unapproved and check-edit-untried, and refuse for a pull request that needs a run (as `need` below judges it) with none
  attempted at its head, one of which that cannot be told, and a merge that does not pin the head
  judged where a run verifies an area it touches, since a later push could then merge with no run
  attempted (claude-config#5284). A run is
  attempted for an area once the pull request's comments hold a well formed record for it that
  speaks for the head (made there, or at an older commit the pull request's own patch has left the
  area alone since), or this machine keeps the record of a run run_session.py start made at the
  head naming it, with the receipt beside that run still that record (#5370). A run at the head
  that is refused (receipt-disagrees, run-not-kept) is no attempt, and the refusal names it and
  why in place of saying no run was attempted. Exit 0 whenever it printed an answer, 2 on usage; a crash prints no JSON, and the hook
  refuses on that.

CLI: merge_check.py modes-calls <bundle>   (claude-config#5317)
  The reads that answer the modes the verdict on <bundle> asks for: gh's words for each, after
  `gh`, one JSON array a line, built by _modes_calls, the builder need() sends its own reads with. It
  prints nothing when the verdict asks for no modes. Exit 0 whenever it printed them, 2 on usage.

CLI: merge_check.py modes-join <answer file>...
  Those reads' answers, in the order they were sent, printed as one answer for modes.json
  (_modes_joined). Exit 0 whenever it printed it, 2 on usage, 4 for a file that is not UTF-8.

CLI: merge_check.py need --repo <owner/name> --pr <n>   (claude-config#5226)
  Asked by a session's merge step before it merges, never by the hook: whether the pull request
  needs a verification run first. Reads GitHub itself through gh, the reads the hook makes, asks
  the verdict above with nothing tallied, and prints {"decision": merge, run or unverified,
  "run_areas", "say", ...} (see need() for every key). For each changed file no bucket owns,
  "owner_hints" and "say" name the area and the exact pattern to add (#5263). Exit 0 whenever it
  printed an answer, 2 on usage, and any other code when it could not answer (4 for a read GitHub did not answer, a list of
  files cut short or an areas.json that does not read), never as no run needed.

CLI: merge_check.py unseen [--detach] [--repo <owner/name>]...   (claude-config#5284)
  Counts the merges no hook saw into the warn tally: for each repository named, or each one whose
  count is due, reads through gh the pull requests merged into its default branch since its tally
  began and appends each one the gate did not judge at the head that merged, judged by need: a pass
  where that says merge, and otherwise not passed with the kind unseen-merge. Left out: a merge
  whose base commit has no areas.json, one in block mode, or one that does not read. A repository is read as the active gh
  account, or as another signed in one where the active one cannot see it. Prints [{repo, ok,
  running, added, judged, skipped, error}]: `running` is a count another process already has in hand, which
  this one leaves alone. Exit 0 when every count was whole and 4 when the list of merges or its areas.json could not be read,
  which adds nothing, is recorded beside the tally and is said wherever the pass rate is. With --detach it starts the
  count in a process of its own and looks for it ending for at most DETACH_LOOK_S: it returns 0,
  printing nothing, while the count still runs or once it ended well, and 4 with the exit said on
  stderr when it failed inside that look. That is how hooks/verification-tally-notice.sh starts it.

Every problem has its own kind, so distinct causes never share a message (L11): github-unreadable,
base-areas-invalid, base-guide-missing, base-guide-invalid, model-check-area (a model check guide
on the base branch, which no run record verifies, #3471), base-guide-kind-unknown,
files-incomplete, unowned-file,
ambiguous-file, no-record, malformed-record, failing-record (the app fails a check or a done when
item), guide-fault (the runner blames the guide for a failing check), check-unreached (the run never
got to see it), each counted apart in the tally and none a pass (#5697), record-not-base-guide,
base-guide-changed (the run was judged by an older copy of the base branch's guide),
check-edit-unapproved (a check this pull request rewrites did not pass, the app meets the new
wording, and Dan has not approved that wording), check-edit-untried (that wording changed after the run,
or the run has another fault, so the area is run again before he is asked),
done-when-changed, stale-record, receipt-other-machine, receipt-missing, receipt-unreadable,
run-not-kept (a run with no record of its own, which a runner from before the kept folder leaves),
receipt-disagrees (the receipt beside a run is not the run's own record, #5370; a record still
held to be written past the reader's limit is receipt-unreadable, quoting record-held),
receipt-mismatch, receipt-not-stopped, record-not-rendered, record-edited, egress-unmeasured,
egress-not-clean, stamp-missing, stamp-failed, stamp-mismatch, no-drive, merge-unpinned,
merge-pinned-elsewhere. The screenshots check (#2516, screenshots.py) has its own, judged under
screenshots.mode and reported under "screenshots": screenshots-missing, screenshots-malformed,
screenshots-receipt-unreadable, screenshots-edited, screenshots-stale, screenshots-missing-shot,
screenshots-bad-link, screenshots-github-unreadable, screenshots-public-not-synthetic,
screenshots-link-unresolved, screenshots-owed (the record judged for an area says its pictures are
owed, which record render writes where they were not all listed and published, #5632).
"""

import copy
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.parse

sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import verification as v  # noqa: E402
import screenshots as shots  # noqa: E402

# GitHub's documented list limits: a pull request's files endpoint returns at most 3000 files, and a
# compare at most 300. A list at the cap may be cut short, so it cannot show a file is absent.
PR_FILES_CAP = 3000
COMPARE_FILES_CAP = 300
LIST_MAX = 8   # files named in one message before "and N more"
# A hunk's header in a patch: where it starts and how many lines it spans, old file then new. A
# count left out is one line.
HUNK_RE = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")
# The two modes git gives a regular file, as GitHub's GraphQL API reports a tree entry's mode: a
# number (measured 33188 and 33261 either side of a commit that only made a file executable). Any
# other is a symbolic link (120000), a submodule (160000) or a folder.
REGULAR_MODES = (0o100644, 0o100755)
# What to do about a read of GitHub that a merge needs whatever its runs: a new run reads it again
# and fails the same way. Never said where trying again may not help, such as a folder of pictures
# GitHub answered for and could not list, which may not be at that commit.
AGAIN = shots.AGAIN


def _read(path):
    try:
        with open(path, errors="strict") as f:
            return f.read()
    except FileNotFoundError:
        return None


def _pages(text):
    """gh api --paginate prints each page's JSON one after another: every page, as one list."""
    dec, out, i, text = json.JSONDecoder(), [], 0, text.strip()
    while i < len(text):
        obj, i = dec.raw_decode(text, i)
        out.extend(obj if isinstance(obj, list) else [obj])
        while i < len(text) and text[i].isspace():
            i += 1
    return out


def _paths(entries):
    """Every path a list of GitHub file entries names, a rename's old path included."""
    out = []
    for e in entries:
        if not isinstance(e, dict):
            continue
        for p in (e.get("filename"), e.get("previous_filename")):
            if isinstance(p, str) and p and p not in out:
                out.append(p)
    return out


def _listed(cmp):
    """Every path a compare's list of files names, or None when it gave no list that can be read:
    no list at all, or one holding anything that is not an entry naming its file. Where a file's
    absence from the list is what decides, a list that cannot be read is never an empty one."""
    files = cmp.get("files")
    if not isinstance(files, list):
        return None
    if not all(isinstance(e, dict) and isinstance(e.get("filename"), str) and e["filename"] for e in files):
        return None
    return _paths(files)


def _named(paths):
    shown = ", ".join(paths[:LIST_MAX])
    return shown + (" and %d more" % (len(paths) - LIST_MAX) if len(paths) > LIST_MAX else "")


def _added(entries):
    """The paths a pull request itself adds, by the status GitHub gives each entry of its list of
    files. A renamed, copied or changed file is not one: the base branch already held it under some
    name."""
    return [e["filename"] for e in entries if isinstance(e, dict) and e.get("status") == "added"
            and isinstance(e.get("filename"), str) and e["filename"]]


def _own_added(base, head, entries):
    """Who owns the files a pull request adds (claude-config#5263). Ownership is read at the base,
    so a pull request cannot exempt its own files, with one narrow case: a file it adds, which the
    base gives no bucket, is owned by an area the base already has when the pull request's own
    areas.json (`head`, parsed, or None when it was not read or does not validate) puts the file in
    that area and in no other bucket. A new exemption and a new area own nothing until they merge.

    Returns {areas, owners {path: area}, clashes [{path, buckets}], refused {path: why}}. `areas` is
    the base's document with each file so owned added to its area's owns by its exact path, never
    by the pattern the head wrote: that pattern may match files the base already holds, and they
    are judged as the base judges them.
    """
    out = {"areas": base, "owners": {}, "clashes": [], "refused": {}}
    loose = v.bucket(base, _added(entries))["unowned"]
    if head is None or not loose:
        return out
    known = v.area_names(base)
    for f in v.bucket(head, loose)["files"]:
        path, bucket = f["path"], f["bucket"]
        if bucket is None:
            if f["matches"]:
                out["clashes"].append({"path": path, "buckets": f["matches"]})
        elif not bucket.startswith("area:"):
            out["refused"][path] = "an exemption this pull request adds, which owns nothing until it merges"
        elif bucket[len("area:"):] not in known:
            out["refused"][path] = "the area %s, which this pull request adds and which owns nothing until it merges" % (
                bucket[len("area:"):])
        elif "*" in path or "?" in path:
            # Its exact path, written as a pattern, would match other files too.
            out["refused"][path] = ("the area %s, which cannot take a file whose name holds * or ?, since a pattern reads"
                                    " those as wildcards" % bucket[len("area:"):])
        else:
            out["owners"][path] = bucket[len("area:"):]
    if out["owners"]:
        out["areas"] = copy.deepcopy(base)
        for a in out["areas"]["areas"]:
            a["owns"] = a["owns"] + [p for p, name in out["owners"].items() if name == a["name"]]
    return out


def _hunks(patch):
    """A patch as GitHub gives it for one file, as its hunks: where each starts and how many lines it
    spans in the old file and in the new, and its lines. None for anything that is not a whole patch
    (no text, a line that belongs to no hunk, a hunk shorter or longer than its header says), so a
    patch GitHub cut short is never read as a smaller change."""
    if not isinstance(patch, str) or not patch:
        return None
    out = []
    for line in patch.split("\n"):
        m = HUNK_RE.match(line)
        if m:
            old, olen, new, nlen = (int(g) if g is not None else 1 for g in m.groups())
            out.append({"old": old, "olen": olen, "new": new, "nlen": nlen, "body": []})
        elif not out or line[:1] not in (" ", "+", "-", "\\"):
            return None
        else:
            out[-1]["body"].append(line)
    for h in out:
        marks = [line[0] for line in h["body"]]
        if h["olen"] != marks.count(" ") + marks.count("-") or h["nlen"] != marks.count(" ") + marks.count("+"):
            return None
    return out


def _whole(entry):
    """The hunks of GitHub's entry for one file, or None unless its patch is there whole: readable by
    _hunks, and adding and removing as many lines as GitHub counts for the file, so a patch that
    stops after a whole hunk is caught too."""
    hunks = _hunks(entry.get("patch"))
    if hunks is None:
        return None
    marks = [line[0] for h in hunks for line in h["body"]]
    counted = [n if isinstance(n, int) and not isinstance(n, bool) else None
               for n in (entry.get("additions"), entry.get("deletions"))]
    return hunks if [marks.count("+"), marks.count("-")] == counted else None


def _blocks(hunks):
    """Each run of changed lines in a patch: (the old file's line it starts at, how many old lines it
    removes, how many lines it puts there). A run that removes nothing goes in before that line."""
    out = []
    for h in hunks:
        at, run = h["old"] if h["olen"] else h["old"] + 1, None
        for line in h["body"]:
            mark = line[0]
            if mark == " ":
                at, run = at + 1, None
            elif mark in "+-":
                if run is None:
                    run = [at, 0, 0]
                    out.append(run)
                run[1 if mark == "-" else 2] += 1
                at += mark == "-"
    return [tuple(run) for run in out]


def _carried(blocks, first, count):
    """How far a change (its _blocks) moves the old file's lines first to first + count - 1, when it
    carries them over whole: None when it removes one of them or puts lines in between them."""
    last, moved = first + count - 1, 0
    for at, removed, added in blocks:
        if removed and at + removed - 1 < first or not removed and at <= first:
            moved += added - removed
        elif at <= last:
            return None
    return moved


def _entry(cmp, path):
    """GitHub's entry for one file in a compare, or None when it lists none."""
    files = cmp.get("files") if isinstance(cmp.get("files"), list) else []
    return next((e for e in files if isinstance(e, dict) and e.get("filename") == path), None)


def _merge_base(cmp):
    """The commit a compare measured its changes from, or None when GitHub named none."""
    mb = cmp.get("merge_base_commit")
    sha = str(mb.get("sha") or "").lower() if isinstance(mb, dict) else ""
    return sha if v.SHA_RE.match(sha) else None


def _merge_since(cmp):
    """Whether a merge commit came between a compare's two commits, in the words the refusal uses:
    that one did when GitHub lists one, that one may have when it lists none but its list stops
    short of all the commits, and None when its whole list holds none."""
    commits = cmp.get("commits") if isinstance(cmp.get("commits"), list) else []
    if any(isinstance(c, dict) and isinstance(c.get("parents"), list) and len(c["parents"]) > 1 for c in commits):
        return "a merge into the branch came since"
    total = cmp.get("total_commits")
    if isinstance(total, int) and not isinstance(total, bool) and total > len(commits):
        return "GitHub lists only the first %d of the %d commits since, so a merge into the branch may be among the" \
               " rest" % (len(commits), total)
    return None


def _cut(cmp):
    """Whether a compare's list of files is at GitHub's cap, so a file may be among those left out."""
    return isinstance(cmp.get("files"), list) and len(cmp["files"]) >= COMPARE_FILES_CAP


def _why_own(then, now, base, cut=()):
    """Why the text of a file changed since a record is not the base branch's change alone, as
    (told, why), or None when it is (claude-config#3574). `told` is True where GitHub's answers show
    the pull request's own change, and False where whose change it was could not be told, so the
    refusal never says the pull request changed a file that was only never compared (L11).

    `then` and `now` are GitHub's entries for the file in the pull request's patch at the record's
    commit and at the head, each measured from where the branch last took in the base branch, and
    `base` its entry in the base branch's change between those two commits. The base alone changed
    it when the pull request's patch has the same hunks at both, line for line with the lines around
    them, and each hunk sits exactly where the base's change carries the lines it rests on. The head's
    file is then the base's file with the hunks the run saw, on the same lines of it.

    Comparing the two patches as text is not enough either way. Line numbers move whenever the base
    adds a line above, and a hunk put back two rows down among identical lines, when the base dropped
    two lines above, has the same text and the same numbers. Only the base's own change says where
    each hunk belongs.

    `cut` names which of "then", "now" and "base" came from a list at GitHub's cap. A file missing
    from such a list may be among those left out, so its absence says nothing. An entry that is
    there is whole whatever the list left out. The file's mode is not in any entry: _why_mode.
    """
    for entry, key, of, absent in (
            (then, "then", "this pull request's patch at the record",
             (True, "GitHub lists no change to it by this pull request at the record")),
            (now, "now", "this pull request's patch at the head",
             (False, "GitHub lists no change to it by this pull request at the head, though its list of this pull"
                     " request's files names it")),
            (base, "base", "the base branch's change since the record",
             (True, "GitHub lists no change to it by the base branch since the record, so the change is this pull"
                    " request's own"))):
        if entry is None and key in cut:
            return False, "GitHub lists only the first %d files of %s, and it is not among them" % (COMPARE_FILES_CAP, of)
        if entry is None:
            return absent
    if any(e.get("status") != "modified" or e.get("previous_filename") for e in (then, now, base)):
        return False, "it was added, removed or renamed, which is not compared line by line"
    a, b, moved = _whole(then), _whole(now), _whole(base)
    if a is None or b is None or moved is None:
        return False, "GitHub gave no patch text for it that can be read whole (a binary or very large file)"
    if [h["body"] for h in a] != [h["body"] for h in b]:
        return True, "this pull request's patch to it differs from its patch at the record"
    blocks = _blocks(moved)
    for x, y in zip(a, b):
        if not x["olen"]:
            return False, "this pull request's patch to it starts from an empty file, which is not compared line by line"
        by = _carried(blocks, x["old"], x["olen"])
        if by is None:
            return True, "the base branch changed lines inside the ones this pull request's patch to it rests on"
        if (y["old"] - x["old"], y["new"] - x["new"]) != (by, by):
            return True, ("this pull request's patch to it is the same text in a different place: the base branch's"
                          " change puts its hunk at line %d of the file, and it is at line %d" % (x["old"] + by, y["old"]))
    return None


def _why_mode(then, at_record, now, at_head):
    """Why a file's mode at the head is not the base branch's change alone, as (told, why) like
    _why_own, or None when it is (claude-config#3574, the review of pull request 3823).

    GitHub's compare carries no mode: a commit that only makes a file executable is listed as
    modified with no patch, and one that also changes its text shows the text patch alone (measured
    on this repository's commits 3e651bc2ba and 9385db6afc). So a file whose patches say the base
    alone changed it is asked about once more. The four modes are the base branch's at the record
    (`then`) and at the head's merge base (`now`), and the branch's at the record and at the head.
    The pull request's change of mode must be the one the run saw: none at both, or the same one at
    both. A mode only the base branch changed is the base's change, like its text. A symbolic link
    or a submodule at any of the four is refused, since its patch is not a file's lines.
    """
    odd = [m for m in (then, at_record, now, at_head) if m not in REGULAR_MODES]
    if odd:
        return False, ("it is not a regular file at every commit compared (GitHub gives mode %o, a symbolic link, a"
                       " submodule or a folder), which is not compared line by line" % odd[0])
    if (then, at_record) == (now, at_head) or (then == at_record and now == at_head):
        return None
    return True, ("this pull request's change to its mode is not the one the run saw (at the record %o on the base"
                  " branch and %o on this branch, at the head %o and %o)" % (then, at_record, now, at_head))


def _why_dropped(then, listed, path):
    """Why a file that changed since a record after a merge, and that the pull request's list of
    changed files at the head does not name, is not the base branch's change alone, as (told, why)
    like _why_own, or None when it is (claude-config#3838).

    `then` is GitHub's compare of the base commit with the record's commit, and `listed` every path
    it names. Read as diverged, the base commit holds commits the record's lacks, so the compare is
    the pull request's patch at the record, measured from where the branch last took in the base
    branch: a file it lists is one the pull request changed when the run was made and no longer
    changes, and a file it does not list is the base branch's alone. Read any other way it is not
    known to be that patch: as ahead the record's commit already held the base commit, so the
    changes listed may be the base branch's own, merged in before the run, and as behind or
    identical it holds no patch at all. Then nothing is told about any file. A file missing from a
    list at GitHub's cap may be among those left out.
    """
    status = then.get("status")
    if status != "diverged":
        return False, ("GitHub compares the base commit with the record's commit as %s, not as diverged, so this pull"
                       " request's patch at the record cannot be read from it" % (status or "unknown"))
    if path in listed:
        return True, "GitHub lists it in this pull request's patch at the record and not in its files at the head"
    if _cut(then):
        return False, ("GitHub lists only the first %d files of this pull request's patch at the record, and it is not"
                       " among them" % COMPARE_FILES_CAP)
    return None


class _Asked:
    """Who asks whose change a file was since a commit, a run record or the pictures: where a read
    that failed is said (`sink`), the asker in the words a refusal uses (`it`), the commit asked
    about (`sha`), what to do about a read that failed (`retry`), and how many were said (`said`)."""

    def __init__(self, sink, it, sha, retry):
        self.sink, self.it, self.sha, self.retry, self.said = sink, it, sha, retry, 0

    def say(self, message):
        self.said += 1
        self.sink(message)


def _modes_request(slug, wanted):
    """The GraphQL read that gives the mode of every (commit, path) in `wanted`, as {query,
    variables}. Every commit and path travels as a variable, never in the query's own text, so a
    file's name cannot change what is asked. Each commit answers with its own oid and each file with
    its own path, so the answer is read by what it says, not by where it sits (_modes_read). One
    read covers any count of commits and files, where the trees API takes one call a commit and the
    contents API gives no mode at all (measured, 2026-11-27); only the length of a command line
    splits it (_modes_calls)."""
    owner, _, name = slug.partition("/")
    commits, paths = sorted({c for c, _ in wanted}), sorted({p for _, p in wanted})
    variables = {"owner": owner, "name": name}
    variables.update(("c%d" % i, c) for i, c in enumerate(commits))
    variables.update(("p%d" % j, p) for j, p in enumerate(paths))
    declared = ["$owner:String!", "$name:String!"] + ["$c%d:GitObjectID!" % i for i in range(len(commits))] \
        + ["$p%d:String!" % j for j in range(len(paths))]
    asked = " ".join("c%d:object(oid:$c%d){... on Commit{oid %s}}" % (i, i, " ".join(
        "f%d:file(path:$p%d){path mode type}" % (j, j) for j, p in enumerate(paths) if (c, p) in wanted))
        for i, c in enumerate(commits))
    return {"query": "query(%s){repository(owner:$owner,name:$name){%s}}" % (",".join(declared), asked),
            "variables": variables}


# The most bytes the words of one modes read may take. macOS gives a program 1 MiB for its
# words and environment together, and the guard on gh hands the whole command to every merge gate in
# an environment variable and in JSON, so one read keeps to a tenth of that. A setting, not a
# measurement.
MODES_ARGS_MAX = 100000


def _modes_args(body):
    """gh's words for a modes read: the document and every variable on the command line, where the
    guard on gh reads the document and sees it merges nothing (claude-config#5308). A document read
    from a file names no pull request, so the guard holds it as a possible merge. -f sends each value
    as the string it is, never as a number, a boolean or a file's contents."""
    return ["api", "graphql", "-f", "query=" + body["query"]] + [
        w for k, val in body["variables"].items() for w in ("-f", "%s=%s" % (k, val))]


def _modes_calls(slug, wanted):
    """gh's words for the reads that give the mode of every (commit, path) in `wanted`: one read, or
    as many as keep each one's words within MODES_ARGS_MAX, every pair asked in exactly one. A part
    too long is cut in half, with a file's commits kept together where they can be. One pair is
    always one read, whatever its length."""
    pairs = sorted(set(wanted), key=lambda w: (w[1], w[0]))
    out, todo = [], [pairs]
    while todo:
        part = todo.pop(0)
        args = _modes_args(_modes_request(slug, set(part)))
        if len(part) > 1 and sum(len(a.encode("utf-8", errors="surrogateescape")) + 1 for a in args) > MODES_ARGS_MAX:
            todo[:0] = [part[:len(part) // 2], part[len(part) // 2:]]
        else:
            out.append(args)
    return out


def _modes_joined(texts):
    """The answers to several modes reads as one answer _modes_read takes: each read's commits side by
    side under one repository, read by what each says (_modes_read), not by its key. One answer is
    kept as GitHub gave it, and so is the first answer that is not one to trust whole, which the
    judge then refuses as it would refuse that answer alone."""
    if len(texts) == 1:
        return texts[0]
    repo = {}
    for i, text in enumerate(texts):
        try:
            answer = json.loads(text)
        except ValueError:
            return text
        if _modes_read(answer) is None:
            return text
        repo.update(("b%d%s" % (i, k), val) for k, val in answer["data"]["repository"].items())
    return json.dumps({"data": {"repository": repo}})


def _modes_read(answer):
    """{(commit, path): mode} out of GitHub's answer to _modes_request, or None when it is not an
    answer to trust whole: not an object, one that reports an error beside its data, or one holding
    no repository. A commit or a file GitHub did not find answers null and is simply not in the
    result, which the caller refuses on."""
    if not isinstance(answer, dict) or answer.get("errors") or not isinstance(answer.get("data"), dict):
        return None
    repo = answer["data"].get("repository")
    if not isinstance(repo, dict):
        return None
    out = {}
    for commit in repo.values():
        if not isinstance(commit, dict):
            continue
        oid = str(commit.get("oid") or "").lower()
        for entry in commit.values():
            if isinstance(entry, dict) and isinstance(entry.get("path"), str) \
                    and isinstance(entry.get("mode"), int) and not isinstance(entry.get("mode"), bool):
                out[(oid, entry["path"])] = entry["mode"]
    return out


def _choose(entries, area, head):
    """The record that speaks for an area, and how it was found: head, older, malformed or none.

    A record made at the head wins; with none, the newest record at any commit, which the caller
    checks against the patch since. A block whose area cannot be read could be this area's, so one
    newer than the choice reads as this area's newest record being broken, not absent (L10).
    """
    mine = [(i, e) for i, e in enumerate(entries) if e["area"] in (area, None)]
    if not mine:
        return None, "none"
    newest_i, newest = mine[-1]
    at_head = [(i, e) for i, e in mine if e["record"] and e["record"]["head_sha"] == head]
    if at_head:
        i, chosen = at_head[-1]
        if newest["record"] is None and newest_i > i:
            return newest, "malformed"
        return chosen, "head"
    if newest["record"] is None:
        return newest, "malformed"
    return newest, "older"


class _Verdict:
    def __init__(self, bundle, home, record=True):
        # `record` False is need() asking before a merge: the same judgment, with nothing tallied.
        self.bundle, self.home, self.record = bundle, home, record
        self.problems = []
        self.edits, self.approved = {}, []
        self.need = {"guides": [], "compares": [], "diffs": [], "modes": None, "listings": [], "repo": False}
        # Every (commit, path) whose mode some area asked about in this pass, and whether one of them
        # is not in the bundle yet. They are asked for together, in one read (asking).
        self.modes_wanted, self.modes_missing = [], False
        self.shots = None
        # The areas a well formed record speaks for the head of, whatever it says (claude-config#5284).
        self.attempted = set()
        # Which changed files no bucket owns, which more than one claims, which this pull request
        # adds and owns itself, why its own areas.json was not used, and which owners that copy
        # gives that did not count (#5263). need() reads it, so it says what the gate does.
        self.ownership = {"unowned": [], "ambiguous": [], "added_owners": {}, "head_not_used": None, "refused": {}}
        view_text = _read(os.path.join(bundle, "view.json"))
        try:
            self.view = json.loads(view_text) if view_text else {}
        except ValueError:
            self.view = {}
        if not isinstance(self.view, dict):
            self.view = {}
        self.slug = (_read(os.path.join(bundle, "slug")) or "").strip()
        self.head = str(self.view.get("headRefOid") or "").lower()
        self.number = self.view.get("number")
        base_sha = str(self.view.get("baseRefOid") or "")
        self.base = base_sha.lower()
        self.where = "%s at %s" % (self.view.get("baseRefName") or "the base branch", base_sha[:7] or "an unknown commit")

    def add(self, kind, area, message):
        self.problems.append({"kind": kind, "area": area, "message": message})

    def path(self, *parts):
        return os.path.join(self.bundle, *parts)

    # -- what GitHub said ----------------------------------------------------------------------

    def github_list(self, name, what):
        """The pages GitHub answered for `name`, or None after saying why there are none."""
        err = _read(self.path(name + ".err"))
        if err is not None:
            self.add("github-unreadable", None, "GitHub could not be read for %s: %s. %s" % (
                what, err.strip().rstrip(".") or "no reason given", AGAIN))
            return None
        raw = _read(self.path(name + ".json"))
        if raw is None:
            self.add("github-unreadable", None, "no answer from GitHub was recorded for %s. %s" % (what, AGAIN))
            return None
        try:
            return _pages(raw)
        except ValueError as e:
            self.add("github-unreadable", None, "GitHub's answer for %s was not JSON: %s. %s" % (what, e, AGAIN))
            return None

    # -- the whole judgment --------------------------------------------------------------------

    def run(self, final):
        try:
            areas = v.parse_areas(_read(self.path("areas.json")) or "")
        except v.VerificationError as e:
            for kind, msg in e.problems:
                self.add("base-areas-invalid", None, "%s on %s is malformed (%s: %s)" % (v.AREAS_PATH, self.where, kind, msg))
            return self.finish(None, [])
        mode = areas["mode"]
        if not v.SHA_RE.match(self.head):
            self.add("github-unreadable", None, "GitHub did not report this pull request's head commit. " + AGAIN)
            return self.finish(mode, [])

        self.judge_pin()
        # From here on `areas` is the base's with the files this pull request adds and owns (#5263).
        areas, touched, pr_files = self.judge_files(areas)
        entries = None
        pages = self.github_list("comments", "this pull request's comments")
        if pages is not None:
            entries = v.comment_records([c.get("body") or "" for c in pages if isinstance(c, dict)])

        guides, chosen = {}, {}
        for name in touched:
            adef = next(a for a in areas["areas"] if a["name"] == name)
            guides[name] = self.base_guide(name, adef["guide"], final)
            if guides[name] is not None and not self.record_can_verify(name, adef["guide"], guides[name]):
                continue
            if entries is not None:
                chosen[name] = _choose(entries, name, self.head)
                rec, how = chosen[name]
                # Asked of every block, since a malformed block newer than a record at the head is
                # the one chosen.
                if any(e["record"] and e["area"] == name and e["record"]["head_sha"] == self.head for e in entries):
                    self.attempted.add(name)
                if how == "older" and not self.have(("compare", rec["record"]["head_sha"])):
                    sha = rec["record"]["head_sha"]
                    if not final and sha not in self.need["compares"]:
                        self.need["compares"].append(sha)
                if how == "older" and rewritten(rec["record"])[0] and not final and not self.have(("head-guides", name)):
                    self.need.setdefault("head_guides", []).append({"area": name, "path": adef["guide"]})
        self.judge_screenshots(areas, touched, pr_files, final)
        if not final and any(self.need.get(k) for k in ("guides", "head_guides", "compares", "listings", "repo")):
            # What every judgment starts from. An area is judged only once these are in.
            self.asking()
            return {"need": self.need}

        for name in touched:
            if name in chosen:
                self.judge_area(areas, name, guides[name], chosen[name], pr_files, final)
        if not final and self.asking():
            # Something changed since an older record or the pictures, after a merge: GitHub is asked
            # whose change it was. The pictures and every area ask in this one pass, so a round of
            # reads answers them all and neither waits on the other (#3838).
            return {"need": self.need}
        asked = self.hold(mode, touched)
        return asked or self.finish(mode, touched)

    def hold(self, mode, touched):
        kinds, held = [kind for kind, _, _ in CAUSES], []
        for name, edits in self.edits.items():
            mine = [p for p in self.problems if p["area"] == name]
            first, *others = [p for p in mine if p["kind"] in kinds]
            first["message"] = ". ".join(p["message"] for p in [first] + others)
            self.problems = [p for p in self.problems if not any(p is o for o in others)]
            if len(others) + 1 == len(mine):
                first["kind"] = "check-edit-unapproved"
                held.append((first, edits))
            else:
                first["kind"] = "check-edit-untried"
                first["message"] += ". This run has another fault, so Dan is not asked to approve that wording on" \
                                    " it: run %s again at %s" % (name, self.head[:7])
        if not held:
            return None
        rest = [p for p in self.problems if p["kind"] != "check-edit-unapproved"]
        untried = any(p["kind"] == "check-edit-untried" for p in rest)
        if (rest and mode == "block") or untried or self.pictures_refuse() or any(self.run_owed(touched)):
            for p, _ in held:
                p["message"] += ". Dan is asked to approve that wording once nothing else holds this merge"
            return None
        edits = [e for _, es in held for e in es]
        raw = _read(self.path("approval.json"))
        if raw is None:
            return {"approval": {"edits": edits}}
        try:
            said = json.loads(raw)
            answer, reason = said["verdict"], str(said.get("reason") or "")
        except (ValueError, KeyError, TypeError, AttributeError):
            answer, reason = "unreadable", "Whether he has approved it could not be read"
        if answer == "covered":
            self.problems = rest
            self.approved = edits
            return None
        for p, _ in held:
            p["message"] += ", so this merge waits for him to approve that wording"
        if reason:
            held[-1][0]["message"] += ". " + reason
        return None

    def pictures_refuse(self):
        sh = self.shots or {"problems": [], "mode": "warn"}
        return bool(sh["problems"]) and sh["mode"] == "block" and not os.path.exists(self.path("allow-no-screenshots"))

    def head_wording(self, name, gpath, edits):
        head, _ = self.head_areas()
        moved = head is not None and gpath not in [a["guide"] for a in head["areas"] if a["name"] == name]
        text = _read(self.path("head-guides", name + ".md"))
        if text is None and not os.path.exists(self.path("head-guides", name + ".absent")):
            return None
        try:
            now = {c["id"]: c["text"] for c in v.parse_guide_of_either_kind(text or "")["checks"]}
        except v.VerificationError:
            now = {}
        return not moved and all(now.get(e["id"]) == e["new"] for e in edits)

    def asking(self):
        """Whether this pass leaves something for the hook to fetch. The modes are asked for here,
        once every area has said which it wants: the answer is one file, so each ask must name them
        all, or one area's answer would replace another's."""
        if self.modes_missing:
            self.need["modes"] = _modes_request(self.slug, self.modes_wanted)
        return any(self.need.values())

    def have(self, parts):
        kind, key = parts
        return any(os.path.exists(self.path(kind, key + ext)) for ext in (".json", ".err", ".md", ".absent"))

    def judge_pin(self):
        pin = (_read(self.path("pin")) or "").strip()
        if not pin.startswith("required"):
            return
        pinned = pin[len("required"):].strip().lower()
        if not pinned:
            self.add("merge-unpinned", None, "this merge does not pin %s, the head these runs were judged at. Add"
                     " --match-head-commit %s to the gh pr merge itself (sha= or expectedHeadOid on an API merge),"
                     " so a push landing after this check cannot merge unjudged" % (self.head[:7], self.head))
        elif pinned != self.head:
            self.add("merge-pinned-elsewhere", None, "this merge pins %s, but the head these runs were judged at is %s."
                     " Pin %s, or let the check read the new head" % (pinned, self.head, self.head))

    def head_areas(self):
        """The pull request's own areas.json as (document, None), or (None, why it is not used). The
        hook reads it at the head only for a pull request whose list of files names it (#5263), so
        with neither an answer nor a failed read in the bundle there is nothing to say."""
        err = _read(self.path("areas.head.err"))
        if err is not None:
            return None, "GitHub could not be read for it: %s" % (err.strip().rstrip(".") or "no reason given")
        text = _read(self.path("areas.head.json"))
        if text is None:
            return None, None
        try:
            return v.parse_areas(text), None
        except v.VerificationError as e:
            return None, "it is malformed: %s" % "; ".join("%s: %s" % p for p in e.problems[:3])

    def judge_files(self, areas):
        """(areas, touched areas, the paths changed), where `areas` is the base's with each file
        this pull request adds and owns itself added to its area (_own_added)."""
        entries = self.github_list("files", "this pull request's changed files")
        if entries is None:
            return areas, [], set()
        paths = _paths(entries)
        listed = len([e for e in entries if isinstance(e, dict)])
        count = self.view.get("changedFiles")
        if isinstance(count, int) and not isinstance(count, bool) and count > listed:
            self.add("files-incomplete", None, "GitHub listed %d of this pull request's %d changed files (its list stops"
                     " at %d), so the areas it touches cannot all be named. Split the pull request" % (listed, count, PR_FILES_CAP))
        head, head_why = self.head_areas()
        own = _own_added(areas, head, entries)
        b = v.bucket(own["areas"], paths)
        clashed = [c["path"] for c in own["clashes"]]
        unowned = [p for p in b["unowned"] if p not in clashed]
        self.ownership = {"unowned": unowned, "ambiguous": [a["path"] for a in b["ambiguous"]] + clashed,
                          "added_owners": own["owners"], "head_not_used": head_why, "refused": own["refused"]}
        if unowned:
            self.add("unowned-file", None, self.unowned_said(unowned, _added(entries), own["refused"], head_why))
        for a in b["ambiguous"]:
            self.add("ambiguous-file", None, "%s is claimed by %s in %s on %s, and every file must land in exactly one"
                     " bucket" % (a["path"], " and ".join(a["buckets"]), v.AREAS_PATH, self.where))
        for c in own["clashes"]:
            self.add("ambiguous-file", None, "%s, which this pull request adds, is claimed by %s in this pull request's own"
                     " %s, and every file must land in exactly one bucket. Leave it to one area %s already has" % (
                         c["path"], " and ".join(c["buckets"]), v.AREAS_PATH, self.where))
        return own["areas"], b["touched_areas"], set(paths)

    def unowned_said(self, unowned, added, refused, head_why):
        """The unowned-file message. A file this pull request adds may take its owner in this pull
        request (#5263); one the base branch already holds needs its owner merged first."""
        new, held = ([p for p in unowned if (p in added) is want] for want in (True, False))
        said = "%s %s owned by no area and no exemption in %s on %s." % (
            _named(unowned), "is" if len(unowned) == 1 else "are", v.AREAS_PATH, self.where)
        if new:
            it = "it" if len(new) == 1 else "them"
            said += (" This pull request adds %s, so %s may take an owner in this pull request: add a pattern for %s to"
                     " the owns of an area %s already has, in this pull request's own %s. A new area and an"
                     " exemption judge nothing until they merge. python3"
                     " ~/.claude/skills/verification-guides/scripts/merge_check.py need --repo %s --pr %s names the"
                     " area and the pattern." % (_named(new), it, it, self.where, v.AREAS_PATH, self.slug, self.number))
            for why in sorted(set(refused.values())):
                said += " This pull request's own %s gives %s to %s." % (
                    v.AREAS_PATH, _named([p for p in new if refused.get(p) == why]), why)
            if head_why:
                said += " This pull request's own %s was not used (%s), so the one on %s judged alone." % (
                    v.AREAS_PATH, head_why, self.where)
        if held:
            said += (" Give %s an owner (an area's owns, or exempt with a why) in a pull request of its own first: the"
                     " base branch already holds %s, and this pull request cannot change what judges a file it did not"
                     " add" % (_named(held), "it" if len(held) == 1 else "them"))
        return said.rstrip(".")

    def base_guide(self, name, gpath, final):
        if os.path.exists(self.path("guides", name + ".absent")):
            self.add("base-guide-missing", name, "its guide %s does not exist on %s" % (gpath, self.where))
            return None
        err = _read(self.path("guides", name + ".err"))
        if err is not None:
            self.add("github-unreadable", name, "GitHub could not be read for its guide %s on %s: %s. %s" % (
                gpath, self.where, err.strip().rstrip("."), AGAIN))
            return None
        text = _read(self.path("guides", name + ".md"))
        if text is None:
            if final:
                self.add("github-unreadable", name, "no answer from GitHub was recorded for its guide %s on %s. %s" % (
                    gpath, self.where, AGAIN))
            else:
                self.need["guides"].append({"area": name, "path": gpath})
            return None
        # A verification.py without the reader of both kinds is an older one, held beside this file
        # by the sync. Its by hand reader returns no kind, which record_can_verify refuses.
        parse = getattr(v, "parse_guide_of_either_kind", v.parse_guide)
        try:
            return parse(text)
        except v.VerificationError as e:
            self.add("base-guide-invalid", name, "its guide %s on %s is malformed: %s" % (
                gpath, self.where, "; ".join(m for _, m in e.problems[:3])))
            return None

    def record_can_verify(self, name, gpath, guide):
        """Whether a run record can verify this area at all, by the kind of its guide on the base
        branch: a served run checks a by hand guide and nothing else. Says why not, and the area is
        then judged by no record, so a pull request that rewrites its guide as another kind cannot
        choose how it is judged. A kind this file does not know is refused, never read as by hand."""
        kind = guide.get("kind")
        if kind == "by-hand":
            return True
        if kind == "model-check":
            self.add("model-check-area", name, "its guide %s on %s is a model check guide. A served run checks no model,"
                     " so no verification-run record verifies this area, and the merge check does not read the guide's"
                     " Last checked section yet (claude-config#3471). Follow the verification-guides skill's Model check"
                     " guides steps for it. Rewriting the guide in this pull request changes nothing: the guide on %s is"
                     " the one that judges" % (gpath, self.where, self.where))
        else:
            self.add("base-guide-kind-unknown", name, "its guide %s on %s was read without a kind this check knows (%r),"
                     " so whether a run record can verify it cannot be told. The verification.py beside this check is"
                     " not the version it was written for: run the config sync and try again" % (gpath, self.where, kind))
        return False

    def judge_area(self, areas, name, guide, choice, pr_files, final):
        entry, how = choice
        if how == "none":
            self.add("no-record", name, "no verification-run record for it is in this pull request's comments. Run the"
                     " verification-guides skill's RUN procedure at %s and post the record it renders" % self.head[:7])
            return
        if how == "malformed":
            self.add("malformed-record", name, "the newest verification-run block that could be its record (comment %d)"
                     " is malformed: %s. Post a fresh record from verification.py record render" % (
                         entry["comment"] + 1, "; ".join("%s: %s" % p for p in entry["errors"][:3])))
            return
        rec = entry["record"]
        at = "the record at %s (receipt %s)" % (rec["head_sha"][:7], rec["receipt_id"])
        if how == "older" and not self.still_describes(areas, name, rec, pr_files, final):
            return
        self.attempted.add(name)
        self.pictures_owed(name, rec, at)
        if not rec["passed"]:
            edits, why = rewritten(rec)
            settled = settled_by_its_note(rec)
            if edits and how == "older":
                gpath = next(a["guide"] for a in areas["areas"] if a["name"] == name)
                same = self.head_wording(name, gpath, edits)
                if same is None:
                    self.add("github-unreadable", None, "GitHub could not be read for the guide of %s at the head, so"
                             " whether it still words %s as the run tried cannot be told. %s" % (
                                 name, ", ".join(e["id"] for e in edits), self.retry()))
                    return
                if not same:
                    self.attempted.discard(name)
                    self.add("check-edit-untried", name, "%s tried this pull request's wording of %s, and the head words it"
                             " another way. Run %s again at %s" % (
                                 at, ", ".join(e["id"] for e in edits), name, self.head[:7]))
                    return
            for kind, says, step in CAUSES:
                bad = [c for c in rec["checks"] + rec["done_when"] if cause(c) == kind]
                if bad:
                    told = "".join(why.get(c["id"], "") for c in bad)
                    if any(c["id"] not in settled for c in bad):
                        told += ". " + step
                    self.add(kind, name, "%s %s %s: %s%s" % (
                        at, says, ", ".join(c["id"] for c in bad),
                        "; ".join("%s %s" % (c["id"], c["note"]) for c in bad[:3]), told))
            if edits:
                self.edits[name] = [dict(e, area=name) for e in edits]
            elif met_rewrites(rec):
                self.add("check-edit-untried", name, "%s shows the app meeting this pull request's new wording of %s, which"
                         " is Dan's to approve, and something else in it did not pass, so he is not asked on it. Settle what"
                         " did not pass, then run %s again at the new head" % (
                             at, ", ".join(e["id"] for e in met_rewrites(rec)), name))
        if guide is not None:
            mine = {c["id"]: c["text"] for c in rec["checks"]}
            missing = [c["id"] for c in guide["checks"] if c["id"] not in mine]
            differ = [c["id"] for c in guide["checks"] if c["id"] in mine and mine[c["id"]] != c["text"]]
            theirs = {c["id"]: c["text"] for c in guide["checks"]}
            if (missing or differ) and rec.get("guide_from") not in (None, self.base):
                self.add("base-guide-changed", name, "%s was judged by the guide of %s as the base branch held it at %s,"
                         " and that guide has changed since: %s. Run %s again; no other area needs it for this" % (
                             at, name, rec["guide_from"][:7], "; ".join(
                                 "%s is new and reads %r" % (c, theirs[c]) if c in missing else
                                 "%s read %r and now reads %r" % (c, mine[c], theirs[c]) for c in missing + differ), name))
            elif missing or differ:
                what = []
                if missing:
                    what.append("it has no %s" % ", ".join(missing))
                if differ:
                    what.append("its %s %s different text" % (", ".join(differ), "has" if len(differ) == 1 else "have"))
                self.add("record-not-base-guide", name, "%s was not run against the guide on %s (%s). A guide this pull"
                         " request changes judges nothing until it merges" % (at, self.where, " and ".join(what)))
        now = [(d["id"], d["text"]) for d in v.done_when_items(self.view.get("body") or "")]
        then = [(d["id"], d["text"]) for d in rec["done_when"]]
        if now != then:
            self.add("done-when-changed", name, "%s answers the done when items %s, but this pull request's body now"
                     " lists %s. Run it again against the current list" % (
                         at, ", ".join(i for i, _ in then) or "none", ", ".join(i for i, _ in now) or "none"))
        self.judge_receipt(name, rec, at)

    def still_describes(self, areas, name, rec, pr_files, final):
        """For a record at an older commit: does it still describe the area at the head? Says why not,
        or asks in self.need for what GitHub has yet to answer."""
        sha = rec["head_sha"]
        err = _read(self.path("compare", sha + ".err"))
        if err is not None:
            self.add("github-unreadable", name, "GitHub could not be read for the changes since its newest record at"
                     " %s: %s. %s" % (sha[:7], err.strip().rstrip("."), self.retry()))
            return False
        raw = _read(self.path("compare", sha + ".json"))
        if raw is None:
            self.add("github-unreadable", name, "no answer from GitHub was recorded for the changes since its newest"
                     " record at %s. %s" % (sha[:7], self.retry()))
            return False
        try:
            cmp = json.loads(raw)
        except ValueError as e:
            self.add("github-unreadable", name, "GitHub's compare of %s with the head was not JSON: %s. %s" % (
                sha[:7], e, self.retry()))
            return False
        status = cmp.get("status") if isinstance(cmp, dict) else None
        if status not in ("ahead", "identical"):
            self.add("stale-record", name, "its newest record is at %s, which is not in this branch's history before %s"
                     " (GitHub compares them as %s: the branch was rebased or force pushed), so it says nothing about"
                     " the head. Run it again at %s" % (sha[:7], self.head[:7], status or "unknown", self.head[:7]))
            return False
        changed = _listed(cmp)
        if changed is None:
            self.add("github-unreadable", name, "GitHub's compare of %s with the head gave no list of files that can be"
                     " read, so whether this area changed since its newest record cannot be told. %s" % (
                         sha[:7], self.retry()))
            return False
        if _cut(cmp):
            self.add("stale-record", name, "its newest record is at %s, and GitHub lists only the first %d files"
                     " changed since, so whether this area changed cannot be told. Run it again at %s" % (
                         sha[:7], COMPARE_FILES_CAP, self.head[:7]))
            return False
        # The pull request's OWN patch: a base change merged into the branch was verified when it
        # merged into the base. In a file the pull request's list names, a change since the record is
        # the base's, the pull request's own, or both, and own_changes says which (#3574). In a file
        # its list does not name, the change is the base's, or the pull request's own commits took
        # out a change the run saw, and dropped says which (#3838). A dropped file counts whichever
        # area or exemption owns it: the run described a patch that held it.
        b = v.bucket(areas, [p for p in changed if p in pr_files])
        mine = [f["path"] for f in b["files"] if f["bucket"] == "area:" + name]
        gone = [p for p in changed if p not in pr_files]
        q = _Asked(lambda message: self.add("github-unreadable", name, message), "its newest record", sha, self.retry())
        told = self.changes(q, cmp, mine, gone, final)
        if told is None:
            return False
        own, dropped = told
        if own or dropped:
            # What GitHub's answers show the pull request changed is said as that. What was only never
            # compared is said as not told, never as a change the pull request made (L11).
            changed, untold = ([p for p, told, _ in own if told is want] for want in (True, False))
            left, unsure = ([p for p, told, _ in dropped if told is want] for want in (True, False))
            parts = []
            if changed and untold:
                parts.append("since then this pull request changed %s in this area, and whether it changed %s could"
                             " not be told" % (_named(changed), _named(untold)))
            elif changed:
                parts.append("since then this pull request changed %s in this area" % _named(changed))
            elif untold:
                parts.append("whether this pull request changed %s in this area since then could not be told" % _named(untold))
            if left:
                parts.append("since then %s changed and %s no longer among the files this pull request changes" % (
                    _named(left), "is" if len(left) == 1 else "are"))
            if unsure:
                parts.append("whether this pull request dropped its change to %s since then could not be told" % _named(unsure))
            what = ", and ".join(parts)
            whys = ["%s: %s" % (p, why) for p, _, why in own + dropped if why]
            self.add("stale-record", name, "its newest record is at %s, and %s, so it says nothing about %s. Run it"
                     " again there%s" % (
                         sha[:7], what, self.head[:7],
                         " (%s, and a record outlives one only where each such file's change is the base branch's"
                         " alone. %s%s)" % (
                             _merge_since(cmp), "; ".join(whys[:LIST_MAX]),
                             "; and %d more" % (len(whys) - LIST_MAX) if len(whys) > LIST_MAX else "") if whys else ""))
            return False
        return True

    def retry(self):
        """What to do about a read of GitHub that the question of whose change it was depends on."""
        return "Try the merge again, or run this area again at %s: a record made at the head needs none of these" \
               " reads" % self.head[:7]

    def rerun(self):
        """What to do about a run's record, or a log kept with it, that cannot be read on this machine."""
        return "Run this area again at %s on this machine: a new run writes a new receipt" % self.head[:7]

    def base_commit(self, q):
        """The pull request's base commit as GitHub reported it, or None after saying it did not."""
        base = str(self.view.get("baseRefOid") or "").lower()
        if v.SHA_RE.match(base):
            return base
        q.say("GitHub did not report this pull request's base commit, so whether the changes since %s at %s are its"
              " own cannot be told. %s" % (q.it, q.sha[:7], q.retry))
        return None

    def changes(self, q, cmp, listed, gone, final):
        """Whose change each file that changed since the commit `q.sha` was, for a run record made
        there or for pictures taken there, as (own, dropped): own_changes' answer for `listed`
        (those the pull request's list of changed files names) and dropped's for `gone` (those it
        does not). None when either is not told, which is never a record that still describes the
        head nor pictures that still show it: GitHub is then being asked for more (self.need), or
        why was said through `q`, here when nothing else said it.
        """
        dropped = self.dropped(q, cmp, gone, final) if gone else []
        if dropped is None and q.said:
            own = None   # the read that failed has been said once: it is not asked for again
        elif dropped and _merge_since(cmp):
            own = []     # stale already, so GitHub is not asked whose change the listed files were
        else:
            own = self.own_changes(q, cmp, listed, final) if listed else []
        if own is None or dropped is None:
            if not q.said and (final or not (self.need["diffs"] or self.modes_missing)):
                q.say("whether the changes since %s at %s are this pull request's own could not be told. %s" % (
                    q.it, q.sha[:7], q.retry))
            return None
        return own, dropped

    def dropped(self, q, cmp, paths, final):
        """Of `paths` (files that changed since the commit `q.sha`, a record's or the one the
        pictures were taken at, and that the pull request's list of changed files at the head does
        not name): those that are not the base branch's change alone, as (path, told, why) like
        own_changes, and None on the same terms (claude-config#3838).

        With no merge commit since that commit every commit between is the pull request's own, so
        each such file is one its commits changed and its list no longer names: the run described
        another patch. Nothing more is asked. After a merge, or when one may have come, the file may
        be one the base branch alone changed, which is most of what a merge of it brings. GitHub's
        compare of the base commit with that commit says which, and _why_dropped holds the rule.
        A file's absence from that compare's list is what clears it, so a list that cannot be read
        clears nothing: it is said as unreadable.
        """
        if not _merge_since(cmp):
            return [(p, True, None) for p in paths]
        base = self.base_commit(q)
        then = self.diff(q, base, q.sha, final) if base else None
        if then is None:
            return None
        listed = _listed(then)
        if listed is None:
            q.say("GitHub's compare of %s with %s gave no list of files that can be read, so whether this pull request"
                  " dropped a change since %s cannot be told. %s" % (base[:7], q.sha[:7], q.it, q.retry))
            return None
        whys = [(p, _why_dropped(then, set(listed), p)) for p in paths]
        return [(p,) + why for p, why in whys if why]

    def own_changes(self, q, cmp, paths, final):
        """Of `paths` (files that the pull request touches and that changed since the commit `q.sha`,
        a record's or the one the pictures were taken at): those that are not the base branch's
        change alone, as (path, told, why).
        `told` is True where the pull request is shown to have changed the file and False where that
        could not be told (_why_own), and why is None when no merge came between. None when GitHub
        has more to answer first (asked for in self.need) or could not be read (said through `q`),
        which is never a record that still describes the head, nor pictures that still show it.

        With no merge commit since the record every such change is the pull request's own, and
        nothing more is asked. After a merge, or when GitHub's list of the commits since was cut
        short so that one may be among those not listed, three more answers say whose change each
        file was:
        GitHub's compare of the base commit with the record's commit and with the head (the pull
        request's patch at each, and where the branch last took in the base branch), and its compare
        of those two merge bases (the base branch's own change). _why_own holds the rule. A compare
        shows no change of mode, so when those three leave every file as the base's change alone,
        one more read gives each file's mode at the four commits, and _why_mode holds that rule.
        """
        if not _merge_since(cmp):
            return [(p, True, None) for p in paths]
        base, sha = self.base_commit(q), q.sha
        if base is None:
            return None
        then = self.diff(q, base, sha, final)
        now = self.diff(q, base, self.head, final)
        if then is None or now is None:
            return None
        was, at = _merge_base(then), _merge_base(now)
        if was is None or at is None:
            q.say("GitHub's compare of %s with %s named no merge base, so whether the changes since %s are its own"
                  " cannot be told. %s" % (base[:7], (sha if was is None else self.head)[:7], q.it, q.retry))
            return None
        branch = self.view.get("baseRefName") or "the base branch"
        if was == at:
            # Said as what was measured, the two merge bases being one commit. That the branch took
            # in nothing from the base is the usual cause, not the only one: a base commit GitHub
            # reports from before the record's own merge base reads the same.
            return [(p, False, "GitHub measures this pull request from the same commit of %s (%s) at the record and"
                     " at the head, so a change of %s's since the record cannot be told from its own" % (
                         branch, was[:7], branch)) for p in paths]
        moved = self.diff(q, was, at, final)
        if moved is None:
            return None
        if moved.get("status") != "ahead":
            return [(p, False, "%s at %s is not a later commit than %s at %s (GitHub compares them as %s), so what %s"
                     " changed between them cannot be told" % (
                         branch, at[:7], branch, was[:7], moved.get("status") or "unknown", branch)) for p in paths]
        capped = [key for key, c in (("then", then), ("now", now), ("base", moved)) if _cut(c)]
        whys = [(p, _why_own(_entry(then, p), _entry(now, p), _entry(moved, p), capped)) for p in paths]
        own = [(p,) + why for p, why in whys if why]
        kept = [p for p, why in whys if why is None]
        if own or not kept:
            # Stale whatever the modes of the files left: nothing more is asked of GitHub.
            return own
        four = (was, sha, at, self.head)
        modes = self.modes(q, [(c, p) for p in kept for c in four], final)
        if modes is None:
            return None
        return [(p,) + why for p, why in ((p, _why_mode(*(modes[(c, p)] for c in four))) for p in kept) if why]

    def modes(self, q, wanted, final):
        """The mode of the file at each (commit, path) of `wanted`, as {(commit, path): mode} holding
        every one of them. None when one is not in the bundle yet (asked for through self.need, or
        said unreadable on the final ask) or GitHub could not be read for them (said): a mode that
        was not read is never a mode nobody changed."""
        self.modes_wanted += [w for w in wanted if w not in self.modes_wanted]
        what = "the mode of %s at the commits compared, which says whether this pull request changed it since %s" % (
            _named(sorted({p for _, p in wanted})), q.it)
        err = _read(self.path("modes.err"))
        if err is not None:
            q.say("GitHub could not be read for %s: %s. %s" % (what, err.strip().rstrip("."), q.retry))
            return None
        raw = _read(self.path("modes.json"))
        table = {}
        if raw is not None:
            try:
                table = _modes_read(json.loads(raw))
            except ValueError as e:
                q.say("GitHub's answer for %s was not JSON: %s. %s" % (what, e, q.retry))
                return None
            if table is None:
                q.say("GitHub's answer for %s reported an error or named no repository. %s" % (what, q.retry))
                return None
        missing = [w for w in wanted if w not in table]
        if not missing:
            return table
        if final and raw is None:
            q.say("no answer from GitHub was recorded for %s. %s" % (what, q.retry))
        elif final:
            q.say("GitHub gave no mode for %s at %s%s, so whether this pull request changed it since %s cannot be told."
                  " %s" % (missing[0][1], missing[0][0][:7],
                           " (nor for %d more)" % (len(missing) - 1) if len(missing) > 1 else "", q.it, q.retry))
        elif not re.fullmatch(r"[^/\s]+/[^/\s]+", self.slug):
            q.say("the repository this merge is in (%s) names no owner and repository, so GitHub cannot be asked for"
                  " %s. %s" % (self.slug or "none given", what, q.retry))
        else:
            self.modes_missing = True
        return None

    def diff(self, q, a, b, final):
        """GitHub's compare of commit `a` with commit `b`, as the bundle holds it. None when it is not
        there yet (asked for in self.need, or said unreadable on the final ask) or could not be read
        (said)."""
        key = "%s...%s" % (a, b)
        what = "the changes from %s to %s, which say whether the changes since %s are its own" % (a[:7], b[:7], q.it)
        err = _read(self.path("compare", key + ".err"))
        if err is not None:
            q.say("GitHub could not be read for %s: %s. %s" % (what, err.strip().rstrip("."), q.retry))
            return None
        raw = _read(self.path("compare", key + ".json"))
        if raw is None:
            if final:
                q.say("no answer from GitHub was recorded for %s. %s" % (what, q.retry))
            elif {"from": a, "to": b} not in self.need["diffs"]:
                self.need["diffs"].append({"from": a, "to": b})
            return None
        try:
            cmp = json.loads(raw)
        except ValueError as e:
            q.say("GitHub's compare of %s with %s was not JSON: %s. %s" % (a[:7], b[:7], e, q.retry))
            return None
        if not isinstance(cmp, dict):
            q.say("GitHub's compare of %s with %s was not a compare. %s" % (a[:7], b[:7], q.retry))
            return None
        return cmp

    def judge_receipt(self, name, rec, at):
        this = v.machine_name()
        rid = rec["receipt_id"]
        if rec["machine"] != this:
            self.add("receipt-other-machine", name, "%s was run on %s, and its receipt lives only there. Merge from %s,"
                     " or run the area again on this machine (%s)" % (at, rec["machine"], rec["machine"], this))
            return
        # The run's own record, which the app the run served cannot write. The receipt beside the
        # run is that app's to rewrite, so it is compared with the record and never judged.
        try:
            r = v.load_record(rid, self.home)
        except v.VerificationError as e:
            kind, msg = e.problems[0]
            if kind == "receipt-missing":
                self.add("receipt-missing", name, "receipt %s, named by its record, is not on this machine: %s" % (rid, msg))
            elif kind in ("run-not-kept", "receipt-disagrees"):
                self.add(kind, name, msg)
            else:
                self.add("receipt-unreadable", name, "receipt %s could not be read (%s: %s). %s" % (rid, kind, msg, self.rerun()))
            return
        wrong = []
        for key, want in (("receipt_id", rid), ("machine", this), ("head_sha", rec["head_sha"]),
                          ("checkout_sha", rec["head_sha"])):
            if r.get(key) != want:
                wrong.append("%s %s, not %s" % (key, r.get(key), want))
        if name not in (r.get("areas") or []):
            wrong.append("areas %s, without %s" % (", ".join(map(str, r.get("areas") or [])) or "none", name))
        if wrong:
            self.add("receipt-mismatch", name, "receipt %s does not describe its record: %s" % (rid, "; ".join(wrong)))
        if not r.get("stopped_at"):
            self.add("receipt-not-stopped", name, "receipt %s shows serve still running (no stop time), so the run is not over" % rid)
        self.judge_rendered(name, rec, rid, at)
        egress = r.get("egress") if isinstance(r.get("egress"), dict) else {}
        verdict = egress.get("verdict")
        why = egress.get("why") or "no reason recorded"
        # What a verdict means depends on the method it was reached by, so one reached by a method
        # this check does not know is no measurement here, whatever it says. A receipt that names
        # no method is from before a run recorded one, and is read as one that measured.
        method = v.egress_method(egress)
        if method is None:
            self.add("egress-unmeasured", name, "receipt %s records egress under an egress method this check does not"
                     " know (%s), so its verdict (%s) cannot be read as a measurement: it is taken as unmeasured. The"
                     " methods are %s. Run the area again with this Mac's verification-guides skill"
                     % (rid, json.dumps(egress["method"]), verdict, " and ".join(v.EGRESS_METHODS)))
        elif verdict in (None, "unmeasured") and method == v.EGRESS_REFUSE:
            self.add("egress-unmeasured", name, "receipt %s records egress as unmeasured (%s), so the run cannot show"
                     " the sandbox refused every connection off this machine, which is what the project's"
                     " egress.method (refuse) rests on. Run the area again on a Mac where the block can be proved at"
                     " both ends of the run" % (rid, why))
        elif verdict in (None, "unmeasured"):
            self.add("egress-unmeasured", name, "receipt %s records egress as unmeasured (%s), so the run cannot show"
                     " the served app reached nothing outside the project's egress.allow. Run the area again on a Mac"
                     " where the egress monitor can measure the whole run" % (rid, why))
        elif verdict != "clean":
            self.add("egress-not-clean", name, "receipt %s records egress as %s, not clean: %s" % (rid, verdict, why))
        stamp, source = r.get("build_stamp"), r.get("build_stamp_source")
        if not stamp:
            if source == "stamp-failed":
                self.add("stamp-failed", name, "the project's stamp command failed during run %s, so nothing shows which"
                         " commit the served app was built from" % rid)
            else:
                self.add("stamp-missing", name, "receipt %s carries no build stamp: the project's %s has no stamp command"
                         " (commands.stamp), so nothing shows which commit the served app was built from. Add one"
                         " that prints the commit the build came from" % (rid, v.AREAS_PATH))
        elif str(stamp).strip().lower() != rec["head_sha"]:
            self.add("stamp-mismatch", name, "receipt %s's build stamp is %s, not %s: the app that was served was not"
                     " built from the commit that was checked" % (rid, stamp, rec["head_sha"]))
        try:
            drives = v.load_drives(rid, self.home)
        except v.VerificationError as e:
            self.add("receipt-unreadable", name, "the drive log of receipt %s could not be read (%s: %s). %s" % (
                rid, *e.problems[0], self.rerun()))
            return
        if not any(d["area"] == name and d["exit"] == 0 for d in drives):
            self.add("no-drive", name, "receipt %s logged no successful drive call for this area, so nothing shows the run"
                     " navigated to it or triggered it" % rid)

    def judge_rendered(self, name, rec, rid, at):
        """Is the posted record exactly one record render wrote for this receipt (#1572)?

        The run's record proves the run happened; only the fingerprint render kept in the run's own
        folder proves the results posted are the ones it rendered, so a comment edited by hand
        afterwards is refused. A fingerprint beside the receipt, where the app the run served can
        write one, proves nothing and is never opened.
        """
        try:
            rendered = v.load_rendered(rid, self.home)
        except v.VerificationError as e:
            self.add("receipt-unreadable", name, "the rendered record log of receipt %s could not be read (%s: %s). %s" % (
                rid, *e.problems[0], self.rerun()))
            return
        if name not in rendered:
            self.add("record-not-rendered", name, "the run of receipt %s keeps no fingerprint of a record render wrote"
                     " for this area, so %s was not written by verification.py record render on this machine (or"
                     " was rendered before render kept fingerprints in the run's own folder). Render it with record"
                     " render and post that comment unchanged" % (rid, at))
        elif v.record_digest(rec) not in rendered[name]:
            self.add("record-edited", name, "%s is not any record verification.py record render wrote for it: the"
                     " comment was changed after it was rendered (a result, a note or a check's text). Post the"
                     " rendered comment unchanged, or run the area again" % at)

    # -- the answer ----------------------------------------------------------------------------

    def finish(self, mode, touched):
        passed = not self.problems
        pr = "PR #%s at %s" % (self.number, self.head[:7] or "an unknown head")
        lines = ["- %s: %s" % (p["area"] or "this merge", p["message"]) for p in self.problems]
        if mode is None:
            text = "Cannot judge this merge's verification runs: %s on %s is malformed, so whether it applies, and in" \
                   " which mode, cannot be told.\n%s\nFix that file, or override deliberately with" \
                   " ALLOW_UNVERIFIED_MERGE=1 <the same command>." % (v.AREAS_PATH, self.where, "\n".join(lines))
            return self.answer(None, False, "refuse", text, touched)
        scope = "every area it touches (%s)" % ", ".join(touched) if touched else "no area (it changes only exempt files)"
        if mode == "block":
            untallied = self.tally_block(passed) if self.record else ""
            if passed:
                text = "%s: %s has a passing verification run at its head.%s" % (
                    pr, scope[0].upper() + scope[1:], self.approved_said())
                return self.answer(mode, True, "allow", text + untallied, touched, say=bool(untallied))
            text = "Refusing to merge %s until every area it touches has a passing verification run there. Judged" \
                   " against %s and its guides on %s, which this pull request cannot change:\n%s\nDeliberate" \
                   " override: ALLOW_UNVERIFIED_MERGE=1 <the same command>." % (pr, v.AREAS_PATH, self.where, "\n".join(lines))
            return self.answer(mode, False, "refuse", text + untallied, touched, say=bool(untallied))
        held = [p for p in self.problems if p["kind"] in ("check-edit-unapproved", "check-edit-untried")]
        if passed:
            body = "%s would pass: %s has a passing verification run at its head.%s" % (pr, scope, self.approved_said())
        else:
            body = "%s would be refused in block mode:\n%s" % (pr, "\n".join(lines))
        untold, owed, unpinned, left_out = self.run_owed(touched)
        tally = self.tally(passed) if self.record else "Not tallied: asked before the merge, not by it."
        says_warn = "%s on %s says mode warn" % (v.AREAS_PATH, self.where)
        override = "Deliberate override: ALLOW_UNVERIFIED_MERGE=1 <the same command>."
        but = "but for a check this pull request rewrites that waits on Dan's approval or on a new run"
        if untold:
            text = "Refusing to merge %s: whether it needs a verification run first cannot be told. Warn mode (%s)" \
                   " merges on a run that failed (%s), never on one that cannot be shown to have been tried:\n%s\n%s\n%s" % (
                       pr, says_warn, but, "\n".join("- this merge: %s" % p["message"] for p in untold), tally, override)
            return self.answer(mode, passed, "refuse", text, touched)
        if owed:
            names = _named(owed)
            # A run that was started at the head and is refused is no attempt, and is never the
            # same as a head no run was started at: it is named, with why it does not count.
            found = "no verification run was attempted at this head for %s" % names if not left_out else \
                "a verification run was started at this head and is refused, so none counts as attempted there for" \
                " %s. Refused, by the id that names this head: %s" % (
                    names, "; ".join("run %s (%s: %s)" % one for one in left_out))
            text = "Refusing to merge %s: %s. Warn mode (%s) merges" \
                   " on a run that failed (%s), never on no run. Do the verification-guides skill's RUN step for %s" \
                   " (python3 ~/.claude/skills/verification-guides/scripts/merge_check.py need --repo %s --pr %s says" \
                   " what it needs), post the record it renders, and merge again. A run counts as attempted for an" \
                   " area once this pull request's comments hold a well formed record for it that speaks for this" \
                   " head, or this machine keeps the record of a run run_session.py start made at this head naming" \
                   " it, with the receipt beside that run still that record." \
                   " %s\n%s\n%s" % (pr, found, says_warn, but, names, self.slug, self.number, body, tally, override)
            return self.answer(mode, passed, "refuse", text, touched)
        if unpinned:
            text = "Refusing to merge %s: it does not pin the head its verification run was judged at, so a later push" \
                   " could merge with no run attempted. Warn mode (%s) merges on a run attempted at the head being" \
                   " merged, whatever that run found (%s). %s\n%s\n%s" % (pr, says_warn, but, body, tally, override)
            return self.answer(mode, passed, "refuse", text, touched)
        if held:
            text = "Refusing to merge %s: it rewrites a check that did not pass in the base branch's words, and the new wording is" \
                   " Dan's to approve in either mode" \
                   " (claude-config#5686).\n%s\n%s\n%s" % (
                       pr, "\n".join("- %s: %s" % (p["area"], p["message"]) for p in held), tally, override)
            return self.answer(mode, passed, "refuse", text, touched)
        text = "Verification merge check, warn mode (%s), so this merge is allowed. %s\n%s" % (says_warn, body, tally)
        return self.answer(mode, passed, "allow", text, touched)

    def approved_said(self):
        if not self.approved:
            return ""
        return " Dan approved the new wording of %s, which the app meets." % _named(
            ["%s %s" % (e["area"], e["id"]) for e in self.approved])

    def run_owed(self, touched):
        """What keeps a warn mode merge from going ahead: the problems that leave it unknown whether
        a run is needed (the ones `need` refuses to answer on, about the pull request as a whole),
        the areas `need` asks a run for that none was attempted at the head of, the problems of
        a merge that does not pin the head judged, where a run verifies an area it touches, and,
        where an area is owed a run, the runs at the head that were refused and so counted for
        none, each as (receipt id, kind, message)."""
        untold = [p for p in self.problems if p["area"] is None and p["kind"] in NEED_STOPS]
        sorted_ = sort_areas(self.problems, touched)
        owed = [a for a in sorted_["run"] if a not in self.attempted]
        left_out = []
        if owed:
            started = set()
            records, left_out = v.runs_at(self.head, self.home)
            for r in records:
                started.update(a for a in r.get("areas") or [] if isinstance(a, str))
            owed = [a for a in owed if a not in started]
        # A run speaks for the head it was judged at. A merge that does not pin that head can land a
        # later push no run was attempted at, so where a run verifies an area it touches it is held
        # for the pin whatever its run found.
        unpinned = [p for p in self.problems if p["kind"] in PIN_KINDS] \
            if sorted_["passing"] or sorted_["run"] or sorted_["held"] else []
        return untold, owed, unpinned, left_out if owed else []

    def tally_line(self, passed, mode=None):
        kinds = [p["kind"] for p in self.problems + ((self.shots or {}).get("problems") or [])]
        v.tally_append(self.slug, self.number, self.head, passed, kinds, home=self.home, mode=mode)

    def tally_block(self, passed):
        try:
            self.tally_line(passed, mode="block")
        except (v.VerificationError, OSError, TypeError, ValueError) as e:
            return "\nThe merge tally could not be written (%s), so this verdict counts toward nothing." % e
        return ""

    def tally(self, passed):
        try:
            self.tally_line(passed)
            p = v.tally_progress(self.slug, home=self.home)
        except (v.VerificationError, OSError, TypeError, ValueError) as e:
            return "The warn tally could not be written (%s), so this verdict counts toward nothing." % e
        n = p["judged"]
        said = "Recorded in the warn tally for %s: %d pull request%s judged" % (self.slug, n, "" if n == 1 else "s")
        unseen = unseen_said(p["unseen"])
        if p["rate"] is None:
            return "%s; the pass rate is measured once %d have been, and Dan is asked about block mode only when it" \
                   " moves.%s" % (said, v.TALLY_WINDOW, unseen)
        return "%s; %d%% of the last %d would have passed, against %d%% when Dan was last asked (or the rate was first" \
               " measured). He is asked whether to switch to block mode when that moves %d points, or holds at %d%% or more for %d days.%s" % (
                   said, v._points(p["rate"]), v.TALLY_WINDOW, v._points(p["last_rate"]), v.TALLY_MOVE_POINTS,
                   v.TALLY_HOLD_POINTS, v.TALLY_HOLD_DAYS, unseen)

    def answer(self, mode, passed, decision, text, touched, say=False):
        sh = self.shots or {"problems": [], "note": "", "mode": "warn"}
        allow_no = os.path.exists(self.path("allow-no-screenshots"))
        say = say or mode == "warn"
        if sh["problems"]:
            say = True
            lines = "\n".join("- %s: %s" % (p["area"] or "this merge", p["message"]) for p in sh["problems"])
            if allow_no:
                text += "\nScreenshots overridden for this command with ALLOW_NO_SCREENSHOTS=1, so these do not" \
                        " refuse it:\n" + lines
            elif self.pictures_refuse():
                decision = "refuse"
                until = ("while a run record of this pull request says its pictures are owed"
                         if all(p["kind"] == "screenshots-owed" for p in sh["problems"])
                         else "until this pull request's body carries its screenshots")
                text += "\nRefusing to merge %s (screenshots.mode" \
                        " is block in %s on %s):\n%s\nDeliberate override: ALLOW_NO_SCREENSHOTS=1 <the same command>." % (
                            until, v.AREAS_PATH, self.where, lines)
            else:
                text += "\nScreenshots, warn mode (screenshots.mode is warn in %s on %s), so they do not refuse this" \
                        " merge. In block mode it would be refused:\n%s" % (v.AREAS_PATH, self.where, lines)
        elif sh["note"] and mode == "warn":
            text += "\n" + sh["note"]
        return {"mode": mode, "passed": passed, "decision": decision, "text": text, "problems": self.problems,
                "touched_areas": touched, "head_sha": self.head, "say": say, "ownership": self.ownership,
                "screenshots": {"mode": sh["mode"], "problems": sh["problems"], "note": sh["note"],
                                "overridden": bool(allow_no and sh["problems"])}}

    # -- the pictures (#2516) ------------------------------------------------------------------

    def judge_screenshots(self, areas, touched, pr_files, final):
        repo_raw = _read(self.path("repo.json"))
        try:
            repo = json.loads(repo_raw) if repo_raw else None
        except ValueError:
            repo = None
        private = repo.get("private") if isinstance(repo, dict) and isinstance(repo.get("private"), bool) else None
        if repo_raw is None and _read(self.path("repo.err")) is None:
            private = "unasked"
        listings = {}
        folder = self.path("shots")
        for fn in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
            commit, ext = os.path.splitext(fn)
            if ext == ".err":
                listings[commit] = _read(os.path.join(folder, fn)) or "GitHub gave no reason"
            elif ext == ".json":
                try:
                    entries = _pages(_read(os.path.join(folder, fn)) or "")
                except ValueError as e:
                    listings[commit] = "GitHub's listing was not JSON: %s" % e
                    continue
                listings[commit] = [e.get("name") for e in entries if isinstance(e, dict) and e.get("type") == "file"]
        body = self.view.get("body") or ""
        found = shots.parse_block(body)
        m, unread = found["manifest"], []
        retry = "Try the merge again, or take the pictures again at %s: pictures taken at the head need none of these" \
                " reads" % self.head[:7]
        out = shots.judge(areas, touched, body, self.head, private, listings, None, home=self.home)
        not_written_here = {"screenshots-edited", "screenshots-receipt-unreadable"} & {p["kind"] for p in out["problems"]}
        if m and m["head_sha"] != self.head and not not_written_here:
            q = _Asked(unread.append, "the pictures", m["head_sha"], retry)
            changed = self.changed_since(q, areas, touched, pr_files, final)
            out = shots.judge(areas, touched, body, self.head, private, listings, changed, home=self.home)
        names = ", ".join(a["name"] for a in shots.ui_areas(areas, touched))
        for why in unread:
            out["problems"].append({"kind": "screenshots-github-unreadable", "area": names, "message": why})
        for sha in out["need"]["compares"]:
            if unread:
                continue
            if not final:
                # With the compare in, what is still not known is whose change it shows, which
                # changed_since has asked for itself.
                if sha not in self.need["compares"] and not self.have(("compare", sha)):
                    self.need["compares"].append(sha)
            else:
                out["problems"].append({"kind": "screenshots-github-unreadable", "area": names, "message":
                                        "no answer from GitHub was recorded for the changes since the pictures at"
                                        " %s. %s" % (sha[:7], retry)})
        if out["need"]["repo"]:
            if not final:
                self.need["repo"] = True
            else:
                out["problems"].append({"kind": "screenshots-github-unreadable", "area": names, "message":
                                        "no answer from GitHub was recorded for whether this repository is public. "
                                        + AGAIN})
        for want in out["need"]["listings"]:
            if not final:
                self.need["listings"].append(want)
            else:
                out["problems"].append({"kind": "screenshots-github-unreadable", "area": names, "message":
                                        "no answer from GitHub was recorded for %s at %s, so whether its pictures"
                                        " exist cannot be told. %s" % (want["folder"], want["commit"][:7], AGAIN)})
        self.shots = out

    def pictures_owed(self, name, rec, at):
        owed = (rec.get("pictures") or {}).get("owed")
        if not owed:
            return
        what = []
        if owed["not_listed"]:
            what.append("%d of its %d head pictures were not among its screenshots" % (
                len(owed["not_listed"]), rec["pictures"]["due"]))
        if not owed["published"]:
            what.append("no %s section was written from its run" % shots.HEADING)
        self.shots["problems"].append({"kind": "screenshots-owed", "area": name, "message": (
            "%s says the pictures of %s are owed (%s): %s. Where the head run took every one of them and its stop ended"
            " clean, write the section (run_session.py compare), render the record again (verification.py record render)"
            " from a draft that lists every head picture in `screenshots` and has no `pictures_owed`, and post it."
            " Otherwise it takes a new head run and the record of that one: a head picture it never took cannot be taken"
            " once it has stopped, and a run whose stop did not end clean can never have its section written"
            % (at, name, " and ".join(what), owed["why"].strip().rstrip(".")))})

    def changed_since(self, q, areas, touched, pr_files, final):
        """The pull request's own files changed since the pictures at `q.sha`, None when not yet
        known; a read that failed is said through `q`.

        A file of a pictured area that changed since is asked about as a run record's is (changes):
        one the pull request's list names counts only where the change is not the base branch's
        alone, and one its list does not name counts where the pull request changed it when the
        pictures were taken and no longer does, or where that cannot be told (claude-config#3838).
        A file of any other area or exemption that the list does not name is not asked about: the
        pictures do not show it."""
        sha = q.sha
        err = _read(self.path("compare", sha + ".err"))
        if err is not None:
            q.say("GitHub could not be read for the changes since the pictures at %s: %s. %s" % (
                sha[:7], err.strip().rstrip("."), q.retry))
            return None
        raw = _read(self.path("compare", sha + ".json"))
        if raw is None:
            return None
        try:
            cmp = json.loads(raw)
        except ValueError as e:
            q.say("GitHub's compare of %s with the head was not JSON: %s. %s" % (sha[:7], e, q.retry))
            return None
        if not isinstance(cmp, dict) or cmp.get("status") not in ("ahead", "identical") or _cut(cmp):
            # Rebased past the pictures, or too many files to tell: every file counts as changed.
            return sorted(pr_files)
        changed = _listed(cmp)
        if changed is None:
            q.say("GitHub's compare of %s with the head gave no list of files that can be read, so whether a pictured"
                  " area changed since the pictures cannot be told. %s" % (sha[:7], q.retry))
            return None
        since = [p for p in changed if p in pr_files]
        pictured = ["area:" + a["name"] for a in shots.ui_areas(areas, touched)]
        shown, gone = ([f["path"] for f in v.bucket(areas, paths)["files"] if f["bucket"] in pictured]
                       for paths in (since, [p for p in changed if p not in pr_files]))
        if not shown and not gone:
            return since
        told = self.changes(q, cmp, shown, gone, final)
        if told is None:
            return None
        return [p for p, _, _ in told[0] + told[1]]


def verdict(bundle, home=None, final=False, record=True):
    return _Verdict(bundle, home, record).run(final)


def _gh(args, token=None):
    """need()'s GitHub reads, through the allowance helper (claude-config#4841): it pages a pull
    request's files and comments, so it stops at the floor kept for merges, and a stop is a read
    GitHub did not answer. Imported here, so the verdict the hook asks for never depends on it.
    With `token`, the call is made as that account, the active account left as it is."""
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "hooks", "lib"))
    try:
        import gh_allowance
    finally:
        sys.path.pop(0)
    try:
        r = gh_allowance.run(list(args), encoding="utf-8", errors="strict", timeout=120,
                             env=dict(os.environ, GH_TOKEN=token) if token else None)
    except gh_allowance.Stopped as e:
        return 1, "", str(e)
    except (OSError, subprocess.TimeoutExpired) as e:
        return 1, "", str(e)
    return r.returncode, r.stdout, r.stderr


# The rounds of reads the merge check may ask for, as require-verification-run.sh allows them.
NEED_ROUNDS = 4
# Problems that stop need() answering at all: what it cannot read is never "no run needed".
NEED_STOPS = ("github-unreadable", "files-incomplete", "base-areas-invalid")
# Problems of a merge that does not pin the head its runs were judged at.
PIN_KINDS = ("merge-unpinned", "merge-pinned-elsewhere")
# Area problems a run cannot mend: the guide on the base branch decides them.
NOT_BY_A_RUN = ("model-check-area", "base-guide-missing", "base-guide-invalid", "base-guide-kind-unknown")
SHA_PAIR = re.compile(r"^[0-9a-f]{40}\Z")
SHOTS_FOLDER = re.compile(r"^pr-[1-9][0-9]*/[0-9a-f]{40}\Z")


CAUSES = (
    ("failing-record", "fails", "Fix the app, then run it again at the new head"),
    ("guide-fault", "says the guide, and not the app, is wrong about",
     "Fix the guide with the wording the record gives, then run it again at the new head"),
    ("check-unreached", "could not reach",
     "That says nothing about the app: give the run a way to reach it, or reword the check, then run it again"),
)


def cause(item):
    if item["result"] == "pass":
        return None
    if item["result"] == v.UNREACHED:
        return "check-unreached"
    return "guide-fault" if item.get("blame") == "guide" else "failing-record"


def settled_by_its_note(rec):
    return {p["id"] for p in rec.get("proposed") or [] if p["new"] is None or p["result"] == "pass"}


def rewrites_of_failed(rec):
    tried = {p["id"]: p for p in rec.get("proposed") or []}
    return [(c, tried[c["id"]]) for c in rec["checks"]
            if c["result"] != "pass" and c["id"] in tried and tried[c["id"]]["old"] == c["text"]]


def met_rewrites(rec):
    return [{"id": c["id"], "old": p["old"], "new": p["new"], "was": c["result"]}
            for c, p in rewrites_of_failed(rec) if p["result"] == "pass"]


def rewritten(rec):
    fails = [c for c in rec["checks"] if c["result"] != "pass"]
    ours = rewrites_of_failed(rec)
    why = {}
    for c, p in ours:
        if p["new"] is None:
            why[c["id"]] = ". This pull request takes %s out, which Dan is not asked about: take it out in a pull" \
                           " request of its own first" % c["id"]
        elif p["result"] == "fail":
            why[c["id"]] = ". The app fails the new wording of %s too: %s" % (c["id"], p["note"])
        elif p["result"] == v.UNREACHED:
            why[c["id"]] = ". The run could not reach the new wording of %s either: %s" % (c["id"], p["note"])
        else:
            why[c["id"]] = ". The app meets this pull request's new wording of %s" % c["id"]
    met = met_rewrites(rec)
    whole = len(met) == len(fails) and all(d["result"] == "pass" for d in rec["done_when"])
    return met if whole else [], why


def sort_areas(problems, touched):
    """Each touched area by what its faults call for, read by need() and by the warn mode merge
    check so the two never ask a run for different areas: {faults (area: [kinds]), passing, run
    (a run can mend every fault), held (Dan's answer mends it), model_check, not_by_a_run [(area, kinds)]}."""
    out = {"faults": {}, "passing": [], "run": [], "held": [], "model_check": [], "not_by_a_run": []}
    for p in problems:
        if p["area"] is not None and p["kind"] not in out["faults"].setdefault(p["area"], []):
            out["faults"][p["area"]].append(p["kind"])
    for name in touched:
        kinds = out["faults"].get(name, [])
        if not kinds:
            out["passing"].append(name)
        elif "model-check-area" in kinds:
            out["model_check"].append(name)
        elif "check-edit-unapproved" in kinds:
            out["held"].append(name)
        elif any(k in NOT_BY_A_RUN for k in kinds):
            out["not_by_a_run"].append((name, kinds))
        else:
            out["run"].append(name)
    return out


def _base_files(slug, base, gh):
    """Every file the base commit holds, as GitHub's recursive tree lists them, or a sentence saying
    why its answer does not give them all. A list cut short is never read as the whole."""
    at = "the files at the base commit %s" % base[:7]
    rc, text, err = gh(["api", "repos/%s/git/trees/%s?recursive=1" % (slug, base)])
    if rc != 0:
        return "GitHub could not be read for %s: %s" % (at, v.first_line(err) or "gh exited %d" % rc)
    try:
        doc = json.loads(text)
    except ValueError:
        return "GitHub's answer for %s was not JSON" % at
    tree = doc.get("tree") if isinstance(doc, dict) else None
    if not isinstance(tree, list) or not all(isinstance(e, dict) and isinstance(e.get("path"), str) for e in tree):
        return "GitHub's answer for %s gave no list that can be read" % at
    if doc.get("truncated"):
        return "GitHub cut its list of %s short" % at
    return [e["path"] for e in tree if e.get("type") == "blob"]


def _nearest_owner(counts, above):
    """(area, reason, majority): the area that owns the most files under the nearest folder, from
    `above` upward, in which any area owns one. `counts` is {folder: {area: files it owns under
    it}}. A tie names no area and looks no higher, and the repository as a whole is never counted:
    there the answer would only be the biggest area, whatever the file is. `majority` is whether
    the area named owns more than half of those files, None with no area: in a folder several areas
    share, the most can be well under half, which is a lead and not a fit."""
    if not above:
        return None, "it sits at the top of the repository, where no folder says which area it belongs with", None
    folder = above
    while folder:
        owned = counts.get(folder)
        if owned:
            top, total = max(owned.values()), sum(owned.values())
            first = sorted(name for name, n in owned.items() if n == top)
            if len(first) > 1:
                return None, "%s each own %d of the files an area owns under %s, a tie" % (
                    " and ".join(first), top, folder), None
            return first[0], "%s owns %d of the %d files an area owns under %s" % (first[0], top, total, folder), \
                top * 2 > total
        folder = folder.rpartition("/")[0]
    return None, "no area owns a file under %s or under a folder above it" % above, None


def owner_hints(areas, unowned, added, tree, changed=()):
    """For the changed files no bucket owns, the area and the exact pattern to add, worked out from
    the files around them (claude-config#5263): [{files, area, pattern, same_pull_request, majority,
    reason}].

    `areas` is the base's areas.json, `added` the paths the pull request itself adds, `tree` every
    file the base commit holds, or a sentence saying why they could not be listed, and `changed`
    every path the pull request changes. The pattern is the topmost folder on the file's path that
    the base does not hold, with everything under it, or the file's own path where the base holds
    every folder above it or the new folder holds a changed file some bucket has already. So it
    never gives a second bucket to a file that has one, and never matches a file the base holds
    unless that file is the one named. The area is _nearest_owner's, counted from the
    folder that pattern sits in. Where no area can be placed, or no pattern written, that field is
    None and `reason` says why: a hint never guesses. `majority` is _nearest_owner's: false marks
    an area that leads a shared folder with half its files or fewer, to be checked before it is
    used. `same_pull_request` is whether the merge check accepts the owner in this pull request,
    which it does only for a file the pull request adds whose name holds no * or ?: such a file is
    a hint of its own with no pattern, never told to add one. `not_counted` is None here; need()
    fills it with why an owner the pull request's own areas.json already gives did not count.
    """
    def hint(files, same, area, pattern, reason, majority=None):
        return {"files": files, "area": area, "pattern": pattern, "same_pull_request": same, "majority": majority,
                "reason": reason, "not_counted": None}

    if isinstance(tree, str):
        return [hint(files, same, None, None, tree) for same in (True, False)
                for files in [[p for p in unowned if (p in added) is same]] if files]
    folders, counts = set(), {}
    for f in v.bucket(areas, tree)["files"]:
        parts = f["path"].split("/")
        name = f["bucket"][len("area:"):] if (f["bucket"] or "").startswith("area:") else None
        for i in range(1, len(parts)):
            folder = "/".join(parts[:i])
            folders.add(folder)
            if name:
                counts.setdefault(folder, {}).setdefault(name, 0)
                counts[folder][name] += 1
    bucketed = [p for p in changed if p not in unowned]
    groups = {}
    for path in unowned:
        parts = path.split("/")
        new = next((d for d in ("/".join(parts[:i]) for i in range(1, len(parts))) if d not in folders), None)
        wild = "*" in path or "?" in path
        if wild or (new and any(p.startswith(new + "/") for p in bucketed)):
            # The new folder also holds a file some bucket has already: a pattern for the whole
            # folder would give that file a second bucket once merged. And a name that reads as a
            # wildcard is named alone, since a pattern for its folder would not make it owned.
            new = None
        groups.setdefault((new or path, new is not None, path in added and not wild), []).append(path)
    out = []
    for (named, is_folder, same), files in groups.items():
        if "*" in named or "?" in named:
            out.append(hint(files, False, None, None, "its name holds * or ?, which a pattern reads as a wildcard, so no"
                            " pattern names it alone and the merge check takes no owner for it from the pull request that"
                            " adds it"))
            continue
        pattern = named + "/**" if is_folder else named
        why_not = v._glob_problem(pattern)
        if why_not:
            out.append(hint(files, same, None, None, "its path cannot be written as a pattern (%s)" % why_not))
            continue
        area, reason, majority = _nearest_owner(counts, named.rpartition("/")[0])
        out.append(hint(files, same, area, pattern, reason, majority))
    return out


def _not_counted(h, head_why, refused):
    """Why an owner the pull request's own areas.json gives a hint's files did not count, or None
    where it gives them none that is known of. `head_why` is why that copy was not used at all
    (a read that failed, a file that does not validate), `refused` {path: the bucket it gave the
    file, which owns nothing}. Without it a session told only to add a pattern adds one the head
    already holds, and is told the same again."""
    it = "it" if len(h["files"]) == 1 else "them"
    parts = ["this pull request's own %s gives %s to %s" % (
        v.AREAS_PATH, _named([p for p in h["files"] if refused.get(p) == why]), why)
        for why in sorted({refused[p] for p in h["files"] if p in refused})]
    if head_why and h["same_pull_request"]:
        parts.append("this pull request's own %s was not used (%s), so whatever owner it gives %s counts for nothing" % (
            v.AREAS_PATH, head_why, it))
    return "; ".join(parts) or None


def _hint_said(h, added, refused):
    """One owner hint as what is owed, for need()'s say sentence. Where the pull request's own
    areas.json already gives the files an owner that did not count (`not_counted`), that is said
    first and the pattern to add is conditional on it, never the whole instruction."""
    files, one = _named(h["files"]), len(h["files"]) == 1
    it = "it" if one else "them"
    if not h["same_pull_request"]:
        held = any(p not in added for p in h["files"])
        owed = "an owner for %s (MAINTAIN, in a pull request of its own%s)" % (
            files, ", since the base branch already holds %s" % it if held else "")
        if h["not_counted"]:
            return "%s: %s" % (owed, h["not_counted"])
        if h["area"]:
            return '%s: "%s" in the owns of area %s is the nearest fit (%s%s)' % (
                owed, h["pattern"], h["area"], h["reason"], "" if h["majority"] else ", no more than half, so check it")
        if held or h["pattern"]:
            return "%s: no area could be placed (%s)" % (owed, h["reason"])
        return "%s: %s" % (owed, h["reason"])
    if h["area"] and not h["majority"]:
        fix = ('area %s owns the most files beside %s, but no more than half (%s), so check that against what the files'
               ' do, then add "%s" to the owns of that area, or of another area the base branch already has, in %s in'
               " this pull request" % (h["area"], it, h["reason"], h["pattern"], v.AREAS_PATH))
    elif h["area"]:
        fix = ('add "%s" to the owns of area %s in %s in this pull request, which the merge check accepts for a file the'
               " pull request adds (%s)" % (h["pattern"], h["area"], v.AREAS_PATH, h["reason"]))
    elif h["pattern"]:
        fix = ('no area could be placed (%s), so choose an area the base branch already has (MAINTAIN) and add "%s" to'
               " its owns in this pull request" % (h["reason"], h["pattern"]))
    else:
        fix = ("no area or pattern could be worked out (%s), so choose both (MAINTAIN). A pattern added to the owns of an"
               " area the base branch already has is accepted for a file the pull request adds" % h["reason"])
    if not h["not_counted"]:
        return "an owner for %s: %s" % (files, fix)
    gone = [p for p in h["files"] if p in refused]
    if gone:
        return "an owner for %s: %s. Take %s out of there, then: %s" % (
            files, h["not_counted"], it if gone == h["files"] else _named(gone), fix)
    return ("an owner for %s: %s. Ask again once that copy reads and validates, and add a pattern only if %s then still"
            " %s no owner: %s" % (files, h["not_counted"], it, "has" if one else "have", fix))


def _posted_by(comments, merged_at):
    last = v._utc_seconds(merged_at)
    if last is None:
        v.fail("github-unreadable", "GitHub gave no time this pull request merged that can be read: %s" % v.quoted(merged_at))
    kept = []
    for c in _pages(comments):
        at = v._utc_seconds(c.get("created_at")) if isinstance(c, dict) else None
        if at is None:
            v.fail("github-unreadable", "GitHub gave a comment with no time it was posted, so whether it was there when"
                   " this pull request merged cannot be told")
        if at <= last:
            kept.append(c)
    return json.dumps(kept)


def need(slug, number, gh=_gh, home=None, merged_at=None):
    """Whether a pull request needs a verification run before it merges (claude-config#5226).

    Asked by the merge steps of /next-issue and /orchestrate before the merge, so the run happens
    rather than the merge check only noting its absence. It gathers from GitHub what
    require-verification-run.sh gathers, in the same rounds, and asks the merge check's own judgment
    (verdict, with nothing tallied), so `merge` means the merge check would accept the run records
    as block mode judges them, and `run` names each area whose faults a run can mend. A read GitHub
    does not answer, a list of files cut short and an areas.json that does not read are refused,
    never answered as no run needed. The pictures are judged by the merge check under their own
    mode and are only reported here.

    For each changed file no bucket owns it also names the area and the exact pattern to add
    (owner_hints, claude-config#5263), from one more read, the files the base commit holds, made
    only then. A read that fails there leaves the hint saying so, never need() unanswered. Where
    the pull request's own areas.json was not used, or gives a file an owner that does not count
    (an exemption or an area it adds), `head_areas_not_used`, `refused_owners`, each hint's
    `not_counted` and `say` state it, so a session is never told only to add what is already there.

    Returns {repo, pr, opted_in, mode, base, head, touched_areas, passing_at_head, run_areas, held_areas (Dan is asked at the merge), faults
    (area: [kinds]), model_check_areas, unowned, ambiguous, added_owners (path: area, the files the
    pull request adds and owns itself), head_areas_not_used (why, or None), refused_owners (path: the
    bucket its own areas.json gave it, which owns nothing), owner_hints, unverified (problems no run
    mends), screenshots
    (kinds), decision, say}, where decision is merge, run or unverified.
    """
    v.tally_file(slug)  # refuses anything that is not owner/name
    pr = str(int(number))
    raw = ["api", "-H", "Accept: application/vnd.github.raw"]

    def read(what, args, absent_ok=False):
        rc, out, err = gh(args)
        if rc == 0:
            return out
        if absent_ok and "HTTP 404" in err:
            return None
        v.fail("github-unreadable", "GitHub could not be read for %s: %s" % (what, v.first_line(err) or "gh exited %d" % rc))

    view_text = read("pull request %s" % pr, ["pr", "view", pr, "--repo", slug, "--json",
                                              "number,url,headRefOid,baseRefOid,baseRefName,body,changedFiles"])
    try:
        view = json.loads(view_text)
        base, head = view["baseRefOid"], view["headRefOid"]
    except (ValueError, KeyError, TypeError):
        view, base, head = {}, None, None
    if not (isinstance(base, str) and v.SHA_RE.match(base) and isinstance(head, str) and v.SHA_RE.match(head)):
        v.fail("github-unreadable", "GitHub did not report the base and head commits of pull request %s" % pr)
    out = {"repo": slug, "pr": int(pr), "opted_in": False, "mode": None, "base": base, "head": head,
           "touched_areas": [], "passing_at_head": [], "run_areas": [], "held_areas": [], "faults": {}, "model_check_areas": [],
           "unowned": [], "ambiguous": [], "added_owners": {}, "head_areas_not_used": None, "refused_owners": {},
           "owner_hints": [], "unverified": [], "screenshots": [], "decision": "merge"}
    areas_text = read("%s at the base commit %s" % (v.AREAS_PATH, base),
                      raw + ["repos/%s/contents/%s?ref=%s" % (slug, v.AREAS_PATH, base)], absent_ok=True)
    if areas_text is None:
        out["say"] = "Pull request %s's base commit holds no %s, so no verification run is needed: merge as usual." % (pr, v.AREAS_PATH)
        return out
    files = read("pull request %s's changed files" % pr, ["api", "--paginate", "repos/%s/pulls/%s/files?per_page=100" % (slug, pr)])
    comments = read("pull request %s's comments" % pr, ["api", "--paginate", "repos/%s/issues/%s/comments?per_page=100" % (slug, pr)])
    if merged_at is not None:
        comments = _posted_by(comments, merged_at)

    with tempfile.TemporaryDirectory(prefix="verify-need.") as work:
        def put(name, text):
            path = os.path.join(work, name)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8", errors="strict") as f:
                f.write(text)

        def fetch(name, what, args, absent=None):
            keep(name, what, gh(args), absent)

        def keep(name, what, got, absent=None):
            """One read for the judge, kept as the hook keeps it: the answer, `absent` on a 404 where
            the judge reads one as absent, or a .err saying why there is none."""
            rc, text, err = got
            stem = name.rsplit(".", 1)[0]
            if rc == 0:
                put(name, text)
            elif "HTTP 404" in err and absent:
                put(stem + absent, "")
            elif "HTTP 404" in err:
                put(stem + ".err", "%s: GitHub answered that it does not exist (HTTP 404)" % what)
            else:
                put(stem + ".err", "%s: %s" % (what, v.first_line(err) or "gh exited %d" % rc))

        put("view.json", view_text)
        put("slug", slug)
        put("pin", "not-required")  # the merge itself pins its head, and the gate judges that then
        put("areas.json", areas_text)
        put("files.json", files)
        put("comments.json", comments)
        try:
            entries = _pages(files)
        except ValueError:
            entries = []  # the judge reads the same answer and says it is not JSON
        if any(isinstance(e, dict) and e.get("filename") == v.AREAS_PATH for e in entries):
            # As the hook does: the pull request's own copy, only where it changes the file (#5263).
            fetch("areas.head.json", "%s at the head commit %s" % (v.AREAS_PATH, head),
                  raw + ["repos/%s/contents/%s?ref=%s" % (slug, v.AREAS_PATH, head)])
        def judge(final=False):
            # verdict(), with the judge kept: its modes_wanted are the pairs need["modes"] asks for.
            j = _Verdict(work, home, record=False)
            return j.run(final), j

        answer, judged = judge()
        rounds = 0
        while "need" in answer:
            rounds += 1
            ask = answer["need"]
            for key, folder, what, sha in (("guides", "guides", "base", base), ("head_guides", "head-guides", "head", head)):
                for g in ask.get(key) or []:
                    enc = "/".join(urllib.parse.quote(p, safe="") for p in g["path"].split("/"))
                    fetch(os.path.join(folder, g["area"] + ".md"), "the guide %s at the %s commit %s" % (g["path"], what, sha),
                          raw + ["repos/%s/contents/%s?ref=%s" % (slug, enc, sha)], absent=".absent")
            for sha in ask.get("compares") or []:
                if SHA_PAIR.match(sha):
                    fetch(os.path.join("compare", sha + ".json"), "the changes from %s to the head %s" % (sha, head),
                          ["api", "repos/%s/compare/%s...%s" % (slug, sha, head)])
            for d in ask.get("diffs") or []:
                if SHA_PAIR.match(d.get("from") or "") and SHA_PAIR.match(d.get("to") or ""):
                    fetch(os.path.join("compare", "%s...%s.json" % (d["from"], d["to"])),
                          "the changes from %s to %s" % (d["from"], d["to"]),
                          ["api", "repos/%s/compare/%s...%s" % (slug, d["from"], d["to"])])
            if ask.get("modes"):
                # The pairs ask["modes"] names, in as many reads as keep each one's words short
                # enough to stand on the command line, and the first read that fails is the answer.
                reads = []
                for args in _modes_calls(judged.slug, judged.modes_wanted):
                    reads.append(gh(args))
                    if reads[-1][0] != 0:
                        break
                rc, _text, err = reads[-1]
                keep("modes.json", "the file modes", (rc, _modes_joined([r[1] for r in reads]) if rc == 0 else "", err))
            if ask.get("repo"):
                fetch("repo.json", "whether %s is public" % slug, ["api", "repos/%s" % slug])
            for lst in ask.get("listings") or []:
                if SHA_PAIR.match(lst.get("commit") or "") and SHOTS_FOLDER.match(lst.get("folder") or ""):
                    fetch(os.path.join("shots", lst["commit"] + ".json"), "the pictures in %s at %s" % (lst["folder"], lst["commit"]),
                          ["api", "repos/%s/contents/%s?ref=%s" % (slug, lst["folder"], lst["commit"])])
            answer, judged = judge(final=rounds >= NEED_ROUNDS)
        if "approval" in answer:
            put("approval.json", json.dumps({"verdict": "unasked"}))
            answer, judged = judge(final=True)

    problems = answer["problems"]
    stops = [(p["kind"], p["message"]) for p in problems if p["kind"] in NEED_STOPS]
    if stops:
        raise v.VerificationError(stops)
    out.update(opted_in=True, mode=answer["mode"], touched_areas=answer["touched_areas"],
               screenshots=sorted({p["kind"] for p in answer["screenshots"]["problems"]}))
    # The judge's own answer for who owns what, so the files named here are the ones the gate names.
    own = answer["ownership"]
    added = _added(entries)
    out.update(unowned=own["unowned"], ambiguous=own["ambiguous"], added_owners=own["added_owners"],
               head_areas_not_used=own["head_not_used"], refused_owners=own["refused"])
    if out["unowned"]:
        out["owner_hints"] = owner_hints(v.parse_areas(areas_text), out["unowned"], added,
                                         _base_files(slug, base, gh), _paths(entries))
        for h in out["owner_hints"]:
            h["not_counted"] = _not_counted(h, own["head_not_used"], own["refused"])
    out["unverified"] = [p["message"] for p in problems
                         if p["area"] is None and p["kind"] not in ("unowned-file", "ambiguous-file")]
    s = sort_areas(problems, answer["touched_areas"])
    out.update(faults=s["faults"], passing_at_head=s["passing"], model_check_areas=s["model_check"], run_areas=s["run"],
               held_areas=s["held"])
    out["unverified"] += ["%s: %s, which a run cannot mend" % (name, ", ".join(kinds)) for name, kinds in s["not_by_a_run"]]
    owed = [_hint_said(h, added, own["refused"]) for h in out["owner_hints"]]
    if out["ambiguous"]:
        owed.append("one owner for %s, which more than one bucket claims (MAINTAIN: a claim this pull request's own %s"
                    " makes is mended in this pull request, any other in a pull request of its own)" % (
                        _named(out["ambiguous"]), v.AREAS_PATH))
    if out["model_check_areas"]:
        owed.append("the Model check guides steps for %s" % _named(out["model_check_areas"]))
    owed += out["unverified"]
    then = ""
    if owed:
        then = (" Still owed, which no run mends: %s. %s" % (
            "; ".join(owed),
            "In mode block the merge check refuses this merge until they are." if out["mode"] == "block" else
            "In mode warn the merge goes ahead without them, unverified there, and the merge check records it."))
    if out["held_areas"]:
        first = ["settle everything else named here"] if out["run_areas"] or (owed and out["mode"] == "block") else []
        if judged.pictures_refuse():
            body = [kind for kind in out["screenshots"] if kind != "screenshots-owed"]
            if body:
                first.append("put right the pictures its body must show (%s)" % _named(body))
            if "screenshots-owed" in out["screenshots"]:
                first.append("post a run record that owes no pictures (screenshots-owed)")
        then += (" A check this pull request rewrites in %s did not pass in the base branch's words, and the app meets the"
                 " new wording, so the merge check"
                 " holds the merge in either mode until Dan approves that wording, and whether he already has is not read here:"
                 " %ssend the merge, and ask him the"
                 " question its refusal gives." % (_named(out["held_areas"]), "first %s, since no question is given until then, and only then "
                                                    % " and ".join(first) if first else ""))
    if out["run_areas"]:
        out["decision"] = "run"
        out["say"] = ("Pull request %s touches %s with no run record the merge check would accept at its head %s: run the"
                      " verification-guides RUN step for %s, and merge once its record is posted. In either mode the"
                      " merge check refuses the merge while no run was attempted there.%s" % (
                          pr, _named(out["run_areas"]), head[:7], ",".join(out["run_areas"]), then))
    elif owed or out["held_areas"]:
        out["decision"] = "unverified"
        out["say"] = "Pull request %s needs no run, but is not verified.%s" % (pr, then)
    elif answer["touched_areas"]:
        out["say"] = "Pull request %s has a run record the merge check accepts for %s: merge." % (pr, _named(out["passing_at_head"]))
    else:
        out["say"] = "Pull request %s touches no checked area, so no verification run is needed: merge as usual." % pr
    return out


# The most pages of closed pull requests one count reads, a hundred a page. Chosen, not measured:
# a count that would need more says so and adds nothing, never a count of the pages it reached.
UNSEEN_PAGES = 30
UNSEEN_ASKS = 40
# How far behind the last whole count the next one reads again, since GitHub's listing can trail a
# merge. Chosen, not measured. A pull request read twice is counted once: the tally is keyed by it.
UNSEEN_OVERLAP_S = 3600
NEXT_FILE = "unseen-next"
# How long the start of a detached count looks for it ending at once (a bad argument, a module that
# will not load), the only ending no record of its own would say. Chosen, not measured: the hook
# pays it at most once a count is due, every 6 hours.
DETACH_LOOK_S = 0.5


# How a merge comes to be in no line of the gate, said wherever the kind unseen-merge is explained.
# The override leaves the gate before it judges.
UNSEEN_HOW = ("on the GitHub website, by another tool, or with ALLOW_UNVERIFIED_MERGE=1 at a head the gate had"
              " not judged")


def unseen_said(state):
    """What a session is told beside the pass rate about the merges no hook saw: nothing while they
    are counted in it, and otherwise that the rate may leave some out, and why."""
    if state["state"] != "uncounted":
        return ""
    since = "since %s" % state["through"] if state["through"] else "yet"
    if state["error"]:
        return (" The merges no hook saw (made %s) could not be counted %s: %s. So that rate may read high."
                % (UNSEEN_HOW, since, state["error"].rstrip(".")))
    return (" The merges no hook saw (made %s) have not been counted %s, so that rate may read high."
            % (UNSEEN_HOW, since))


# GitHub's answers that mean the account asking cannot see the repository, where another signed in
# one may: it answers 404 for a private repository an account has no access to.
OTHER_ACCOUNT = ("HTTP 401", "HTTP 403", "HTTP 404")


def _reader(slug, gh):
    """(gh as the account that can read the repository, GitHub's answer about the repository).

    The active account first. Where GitHub tells it the repository is not there or not its to
    read, each other account signed in to github.com is tried by its token, the active account
    never switched, and the first that reads the repository makes every later read of the count.
    A failure of any other kind is a failed read and no other account is asked: GitHub not
    answering is not an account that cannot see."""
    what = ["api", "repos/%s" % slug]
    rc, out, err = gh(what)
    if rc == 0:
        return gh, out
    first = v.first_line(err) or "gh exited %d" % rc
    if not any(k in err for k in OTHER_ACCOUNT):
        v.fail("github-unreadable", "GitHub could not be read for the repository %s: %s" % (slug, first))
    _rc, said, _err = gh(["auth", "status", "--json", "hosts"])
    try:
        entries = json.loads(said)["hosts"]["github.com"]
    except (ValueError, KeyError, TypeError):
        entries = []
    others = [e["login"] for e in entries if isinstance(e, dict) and isinstance(e.get("login"), str) and e["login"]
              and e.get("active") is not True] if isinstance(entries, list) else []
    for login in others:
        rc, token, _err = gh(["auth", "token", "-u", login])
        token = token.strip() if rc == 0 else ""
        if not token:
            continue

        def as_login(args, token=token):
            return gh(args, token=token)

        rc, out, _err = as_login(what)
        if rc == 0:
            return as_login, out
    v.fail("github-unreadable", "GitHub could not be read for the repository %s under any signed in account (%d"
           " tried): %s" % (slug, 1 + len(others), first))


def _unseen_found(slug, gh, home):
    """The merged pull requests to add for one repository, oldest first, and how many were left out
    by reason. Every read is made before anything is returned, so a read that fails adds nothing."""
    events = v.tally_summary(slug, home)["events"]
    if not events:
        return [], {}, gh
    began = min(t for t, _e in events)
    through = v.tally_unseen_read(slug, home)["through"]
    since = began if through is None else max(began, through - UNSEEN_OVERLAP_S)

    def read(what, args, absent_ok=False):
        rc, out, err = gh(args)
        if rc == 0:
            return out
        if absent_ok and "HTTP 404" in err:
            return None
        v.fail("github-unreadable", "GitHub could not be read for %s: %s" % (what, v.first_line(err) or "gh exited %d" % rc))

    def short(what):
        v.fail("github-unreadable", "GitHub's answer for %s was not one this count can read" % what)

    gh, about = _reader(slug, gh)
    try:
        default = json.loads(about)["default_branch"]
    except (ValueError, KeyError, TypeError):
        default = None
    if not isinstance(default, str) or not default:
        short("the repository %s, which named no default branch" % slug)
    merged, page, done = [], 0, False
    while not done:
        page += 1
        if page > UNSEEN_PAGES:
            v.fail("github-unreadable", "%s has more closed pull requests updated since %s than the %d pages this count"
                   " reads, so its merged pull requests cannot all be named" % (slug, v._iso(since), UNSEEN_PAGES))
        what = "the closed pull requests of %s (page %d)" % (slug, page)
        try:
            rows = json.loads(read(what, ["api", "repos/%s/pulls?state=closed&base=%s&sort=updated&direction=desc"
                                          "&per_page=100&page=%d" % (slug, urllib.parse.quote(default, safe=""), page)]))
        except ValueError:
            rows = None
        if not isinstance(rows, list):
            short(what)
        for row in rows:
            try:
                updated = v._utc_seconds(row["updated_at"])
                number, head, base = row["number"], row["head"]["sha"], row["base"]
                at = None if row["merged_at"] is None else v._utc_seconds(row["merged_at"])
                ok = (updated is not None and isinstance(number, int) and not isinstance(number, bool)
                      and v.SHA_RE.match(head or "") and v.SHA_RE.match(base["sha"] or "")
                      and isinstance(base["ref"], str) and (row["merged_at"] is None or at is not None))
            except (KeyError, TypeError):
                ok = False
            if not ok:
                short(what)
            if updated < since:
                # Newest update first, and a merge is an update, so nothing older merged since.
                done = True
                break
            if at is not None and at >= began and base["ref"] == default:
                merged.append({"pr": number, "head": head, "base": base["sha"], "at": at, "merged_at": row["merged_at"]})
        if len(rows) < 100:
            done = True
    # Read after the listing: the gate writes its line before the merge it judges, and the listing
    # shows a pull request only once merged, so a line the gate wrote for any of these is in by now.
    prs = v.tally_summary(slug, home)["prs"]
    found, skipped = [], {}
    for m in sorted(merged, key=lambda m: (m["at"], m["pr"])):
        entry = prs.get(m["pr"])
        if entry is not None and entry.get("head_sha") == m["head"]:
            continue
        # What the gate reads to know whether it tallies a merge: areas.json at the base commit.
        text = read("%s at the base commit %s of pull request %d" % (v.AREAS_PATH, m["base"], m["pr"]),
                    ["api", "-H", "Accept: application/vnd.github.raw",
                     "repos/%s/contents/%s?ref=%s" % (slug, v.AREAS_PATH, m["base"])], absent_ok=True)
        if text is None:
            why = "not-opted-in"
        else:
            try:
                why = None if v.parse_areas(text)["mode"] == "warn" else "block-mode"
            except v.VerificationError:
                why = "areas-invalid"
        if why:
            skipped[why] = skipped.get(why, 0) + 1
        else:
            found.append(m)
    return found, skipped, gh


def _unseen_need(slug, m, gh, home):
    try:
        got = need(slug, m["pr"], gh=gh, home=home, merged_at=m["merged_at"])
    except v.VerificationError as e:
        return {"passed": False, "kinds": [], "need": {"decision": "unread", "why": "; ".join(said for _k, said in e.problems)}}
    except (OSError, UnicodeError, ValueError, TypeError) as e:
        return {"passed": False, "kinds": [], "need": {"decision": "unread", "why": "%s: %s" % (type(e).__name__, e)}}
    if got["head"] != m["head"]:
        return {"passed": False, "kinds": [], "need": {"decision": "unread", "why": (
            "GitHub answered about the head %s, and %s is the one that merged" % (got["head"][:7], m["head"][:7]))}}
    found = {k for ks in got["faults"].values() for k in ks}
    found |= {k for k, paths in (("unowned-file", got["unowned"]), ("ambiguous-file", got["ambiguous"])) if paths}
    return {"passed": got["decision"] == "merge", "kinds": sorted(found),
            "need": {"decision": got["decision"], "why": got["say"]}}


def _unseen_unjudged(slug, home, found):
    new = {m["pr"] for m in found}
    return [{"pr": pr, "head": e["head_sha"], "merged_at": e.get("merged_at"), "need": e.get("need")}
            for pr, e in v.tally_summary(slug, home)["prs"].items()
            if pr not in new and v.TALLY_UNSEEN in (e.get("kinds") or [])
            and (e.get("need") or {}).get("decision", "unread") == "unread"]


def unseen(slug, gh=_gh, home=None, now=None):
    now = time.time() if now is None else now
    out = {"repo": slug, "ok": True, "running": False, "added": [], "judged": [], "skipped": {}, "error": None}
    lock = None
    try:
        lock = v.tally_unseen_lock(slug, home)
        if lock is None:
            out["running"] = True
            return out
        v.tally_unseen_write(slug, home, started=now)
        found, out["skipped"], gh = _unseen_found(slug, gh, home)
        before = _unseen_unjudged(slug, home, found)
        later = {"passed": False, "kinds": [], "need": {"decision": "unread", "why": (
            "one count asks about at most %d merges, so the next count asks about this one" % UNSEEN_ASKS)}}
        for n, m in enumerate(found):
            got = _unseen_need(slug, m, gh, home) if n < UNSEEN_ASKS else later
            v.tally_append(slug, m["pr"], m["head"], got["passed"], got["kinds"] + [v.TALLY_UNSEEN] * (not got["passed"]),
                           home=home, merged_at=m["merged_at"], need=got["need"])
            out["added"].append(m["pr"])
        room = max(0, UNSEEN_ASKS - len(found))
        if len(before) > room:
            turn = int(now // v.TALLY_UNSEEN_RETRY_S) % len(before)
            before = before[turn:] + before[:turn]
        for m in before[:room]:
            got = _unseen_need(slug, m, gh, home)
            if got["need"]["decision"] == "unread" and m["need"]:
                continue
            v.tally_append(slug, m["pr"], m["head"], got["passed"], got["kinds"] + [v.TALLY_UNSEEN] * (not got["passed"]),
                           home=home, merged_at=m["merged_at"], need=got["need"], rejudges=True)
            out["judged"].append(m["pr"])
        v.tally_unseen_write(slug, home, through=now, error=None)
    except v.VerificationError as e:
        out.update(ok=False, error="; ".join(m for _k, m in e.problems))
    except (OSError, UnicodeError, ValueError, TypeError) as e:
        out.update(ok=False, error="%s: %s" % (type(e).__name__, e))
    try:
        if not out["ok"]:
            try:
                v.tally_unseen_write(slug, home, failed=now, error=out["error"])
            except OSError as e:
                out["error"] += " (and that could not be recorded: %s)" % e
    finally:
        if lock is not None:
            lock.close()
    return out


def unseen_claim(home=None, now=None):
    """The repositories whose count is due now, each marked as started so no other session starts
    it too, and the time the hook next has anything to start written where it reads it."""
    now = time.time() if now is None else now
    due = []
    for slug in v.tally_repos(home):
        try:
            if v.tally_unseen_next(slug, home, now) <= now:
                v.tally_unseen_write(slug, home, started=now)
                due.append(slug)
        except (v.VerificationError, OSError):
            continue
    _write_next(home, now)
    return due


def _write_next(home, now):
    """When verification-tally-notice.sh next has a count to start, in whole seconds, so it can tell
    without starting python after every Bash call. Never later than one interval away: a tally the
    gate starts in between is counted by then."""
    times = [now + v.TALLY_UNSEEN_EVERY_S]
    for slug in v.tally_repos(home):
        try:
            times.append(v.tally_unseen_next(slug, home, now))
        except v.VerificationError:
            continue
    path = os.path.join(v.tally_dir(home), NEXT_FILE)
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        tmp = "%s.tmp.%d" % (path, os.getpid())
        with open(tmp, "w", encoding="utf-8", errors="strict") as f:  # digits only, so strict refuses nothing
            f.write("%d\n" % max(min(times), 0))
        os.replace(tmp, path)
    except OSError:
        pass  # without it the hook asks at every call, which costs time and loses nothing


def unseen_all(repos=None, gh=_gh, home=None, now=None):
    """Count the named repositories, or each one whose count is due, and say what each came to."""
    now = time.time() if now is None else now
    out = [unseen(slug, gh=gh, home=home, now=now) for slug in (unseen_claim(home, now) if repos is None else repos)]
    _write_next(home, now)
    return out


def _unseen_command(argv):
    """merge_check.py unseen [--detach] [--repo <owner/name>]...; None for words that are not it."""
    detach, repos, i = False, [], 0
    while i < len(argv):
        if argv[i] == "--detach":
            detach = True
        elif argv[i] == "--repo" and i + 1 < len(argv):
            i += 1
            repos.append(argv[i])
        else:
            return None
        i += 1
    for slug in repos:
        v.tally_file(slug)  # refuses anything that is not owner/name
    if detach:
        due = repos or unseen_claim()
        if due:
            # In a session of its own with nothing of the caller's open, so once the look below ends
            # the hook that started it waits on nothing and its output is held by nothing.
            words = [sys.executable, os.path.abspath(__file__), "unseen"]
            for slug in due:
                words += ["--repo", slug]
            proc = subprocess.Popen(words, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                    stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)
            # A count still running when this look ends says how it ended in its record, which the
            # notice reads. One that failed inside the look is said here too, since it may have ended
            # before writing a record (a bad argument, a module that would not load).
            try:
                rc = proc.wait(timeout=DETACH_LOOK_S)
            except subprocess.TimeoutExpired:
                return 0
            if rc != 0:
                # Recorded as the count's own failure, so the question says these merges are
                # uncounted and why, and the retry after a failure applies; the hook keeps no stderr.
                why = "the count ended as it started (exit %s)" % rc
                at = time.time()
                for slug in due:
                    try:
                        mark = v.tally_unseen_read(slug, None)
                        began = mark.get("started") or 0
                        if any((mark.get(k) or 0) >= began and mark.get(k) for k in ("failed", "through")):
                            continue  # the count wrote how it ended, which says more than its exit
                        v.tally_unseen_write(slug, None, failed=at, error=why)
                    except (v.VerificationError, OSError):
                        pass  # the next due start tries again, and says it then
                print("merge_check: unseen: %s: %s" % (", ".join(due), why), file=sys.stderr)
                return 4
        return 0
    out = unseen_all(repos or None)
    print(json.dumps(out, indent=2))
    for o in out:
        if not o["ok"]:
            print("merge_check: unseen: %s: %s" % (o["repo"], o["error"]), file=sys.stderr)
    return 0 if all(o["ok"] for o in out) else 4


def main(argv):
    if argv[:1] == ["unseen"]:
        try:
            rc = _unseen_command(argv[1:])
        except v.VerificationError as e:
            for kind, msg in e.problems:
                print("merge_check: %s: %s" % (kind, msg), file=sys.stderr)
            return e.code
        if rc is not None:
            return rc
    # The number by an ASCII pattern: str.isdigit also passes digits int() cannot read.
    if len(argv) == 5 and argv[0] == "need" and argv[1] == "--repo" and argv[3] == "--pr" \
            and re.match(r"^[0-9]{1,9}\Z", argv[4]):
        try:
            print(json.dumps(need(argv[2], argv[4]), indent=2))
        except v.VerificationError as e:
            for kind, msg in e.problems:
                print("merge_check: %s: %s" % (kind, msg), file=sys.stderr)
            return e.code
        except UnicodeDecodeError as e:
            print("merge_check: an answer from GitHub holds a byte that is not UTF-8 (0x%02x at offset %d)"
                  % (e.object[e.start], e.start), file=sys.stderr)
            return 4
        return 0
    if len(argv) == 2 and argv[0] == "modes-calls":
        try:
            judged = _Verdict(argv[1], None, record=False)
            asked = judged.run(False)
        except UnicodeDecodeError as e:
            print("merge_check: a file in the bundle holds a byte that is not UTF-8 (0x%02x at offset %d)"
                  % (e.object[e.start], e.start), file=sys.stderr)
            return 4
        if (asked.get("need") or {}).get("modes"):
            for call in _modes_calls(judged.slug, judged.modes_wanted):
                print(json.dumps(call))
        return 0
    if len(argv) >= 2 and argv[0] == "modes-join":
        texts = []
        for path in argv[1:]:
            try:
                with open(path, encoding="utf-8", errors="strict") as f:
                    texts.append(f.read())
            except UnicodeDecodeError as e:
                print("merge_check: the answer %s holds a byte that is not UTF-8 (0x%02x at offset %d)"
                      % (path, e.object[e.start], e.start), file=sys.stderr)
                return 4
        sys.stdout.write(_modes_joined(texts))
        return 0
    if len(argv) in (2, 3) and argv[0] == "verdict" and argv[2:] in ([], ["--final"]):
        try:
            # Named apart from the module `v`, which a local of that name hides for the whole function.
            said = verdict(argv[1], final=argv[2:] == ["--final"])
        except UnicodeDecodeError as e:
            # Read strictly and refused by name (claude-config#1923): the bundle decides a merge.
            print("merge_check: a file in the bundle holds a byte that is not UTF-8 (0x%02x at offset %d)"
                  % (e.object[e.start], e.start), file=sys.stderr)
            return 4
        print(json.dumps(said, indent=2))
        return 0
    print("merge_check: usage: merge_check.py verdict <bundle> [--final] | merge_check.py modes-calls <bundle>"
          " | merge_check.py modes-join <answer file>... | merge_check.py need --repo <owner/name> --pr <n>"
          " | merge_check.py unseen [--detach] [--repo <owner/name>]...",
          file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main(sys.argv[1:]))
