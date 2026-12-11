#!/usr/bin/env bash
# tools/gh-bulk-scan.py must fail on a script that reads GitHub in bulk without the allowance helper
# (payload/hooks/lib/gh-allowance.sh or gh_allowance.py, claude-config#4841), and pass the real
# repository. Each planted reader is a file in a throwaway repository of its own, so the scan judges
# it exactly as it judges a tracked file of this one; each is seen to fail before its fixed twin is
# seen to pass (L1). Nothing here runs gh.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCAN="$ROOT/tools/gh-bulk-scan.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
check(){ if [[ "$3" == *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:3000}"; fi; }
check_not(){ if [[ "$3" != *"$2"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (should not contain '$2')"; echo "  actual: ${3:0:3000}"; fi; }
exits(){ if [ "$2" -eq "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: exit $3, expected $2"; echo "  output: ${4:0:3000}"; fi; }

# plant <name> <path> : a repository holding one tracked file, its text on stdin.
plant(){
  local dir="$WORK/$1"
  mkdir -p "$dir/$(dirname "$2")"
  cat > "$dir/$2"
  git -C "$dir" init -q
  git -C "$dir" add -A
}
scan(){ out="$(python3 "$SCAN" "$WORK/$1" 2>&1)"; rc=$?; }

# 1. A raw paginated listing of the whole repository.
plant paginate bin/count-branches.sh <<'SH'
#!/usr/bin/env bash
gh api --paginate "repos/$1/branches?per_page=100" --jq '.[].name' | wc -l
SH
scan paginate
exits "a raw paginated listing fails the scan" 1 "$rc" "$out"
check "naming the file, the line and the kind" "bin/count-branches.sh:2: paginate:" "$out"
plant paginate-fixed bin/count-branches.sh <<'SH'
#!/usr/bin/env bash
. "$(dirname "$0")/gh-allowance.sh"
gha_gh api --paginate "repos/$1/branches?per_page=100" --jq '.[].name' | wc -l
SH
scan paginate-fixed
exits "the same listing through gha_gh passes" 0 "$rc" "$out"

# 2. A raw read once per item, in a loop that reads on through every item.
plant loop tools/each-issue.sh <<'SH'
#!/usr/bin/env bash
for n in $(seq 1 500); do
  gh issue view "$n" --json title
done
SH
scan loop
exits "a raw read once per item fails the scan" 1 "$rc" "$out"
check "as a loop" "tools/each-issue.sh:3: loop:" "$out"

# 3. A loop that leaves at its first answer reads once, as one trying each account in turn does. The
#    read stands behind a GH_TOKEN="$(...)" lead, so its twin that reads on through every account is
#    seen to fail first: the pass below is the break, never a read the scan did not see.
plant every-answer tools/each-account.sh <<'SH'
#!/usr/bin/env bash
for login in work personal; do
  if out="$(GH_TOKEN="$(gh auth token -u "$login")" gh repo view "$1" --json name)"; then
    echo "$out"
  fi
done
SH
scan every-answer
exits "the same loop reading on through every account fails the scan" 1 "$rc" "$out"
check "as a loop, the read behind its GH_TOKEN lead seen" "tools/each-account.sh:3: loop:" "$out"
plant first-answer tools/try-accounts.sh <<'SH'
#!/usr/bin/env bash
for login in work personal; do
  if out="$(GH_TOKEN="$(gh auth token -u "$login")" gh repo view "$1" --json name)"; then
    echo "$out"; break
  fi
done
SH
scan first-answer
exits "a loop that leaves at its first answer passes" 0 "$rc" "$out"

# 4. Stepping a page number through a listing by hand.
plant page-loop tools/pages.sh <<'SH'
#!/usr/bin/env bash
page=1
while :; do
  got="$(gh api "repos/$1/pulls?state=all&per_page=100&page=$page")"
  [ "$got" = "[]" ] && break
  page=$((page + 1))
done
SH
scan page-loop
exits "a hand stepped page number fails the scan" 1 "$rc" "$out"
check "as a page loop" "tools/pages.sh:4: page-loop:" "$out"

# 5. One item's own listing is bounded by that item, not by the repository.
plant one-item tools/pr-files.sh <<'SH'
#!/usr/bin/env bash
gh api --paginate "repos/$1/pulls/$2/files?per_page=100" --jq '.[].filename'
SH
scan one-item
exits "one pull request's own files pass" 0 "$rc" "$out"

# A heredoc's body is a stand in the file writes, not the file's own reads, however its end marker
# is quoted; the read after the body is the file's own again.
plant heredoc-body tools/write-stub.sh <<'SH'
#!/usr/bin/env bash
cat > "$1" <<\STUB
gh api --paginate "repos/o/r/branches"
STUB
cat > "$2" <<E"ND"
gh api --paginate "repos/o/r/tags"
END
SH
scan heredoc-body
exits "a read written into a heredoc's body passes, the marker quoted by a backslash or in part" 0 "$rc" "$out"
plant heredoc-then-read tools/write-stub.sh <<'SH'
#!/usr/bin/env bash
cat > "$1" <<\STUB
echo stub
STUB
gh api --paginate "repos/$slug/branches"
SH
scan heredoc-then-read
exits "a read after the heredoc ends is judged" 1 "$rc" "$out"
check "on its own line" "tools/write-stub.sh:5: paginate:" "$out"

# 6. Python: --paginate handed to gh by a file that does not use the twin, and a read per item.
plant python lib/reader.py <<'PY'
import subprocess
def branches(repo):
    return subprocess.run(["gh", "api", "--paginate", "repos/%s/branches" % repo], capture_output=True)
def titles(numbers):
    for n in numbers:
        subprocess.run(["gh", "issue", "view", str(n)], capture_output=True)
PY
scan python
exits "a Python bulk reader fails the scan" 1 "$rc" "$out"
check "its paginated listing" "lib/reader.py:3: paginate:" "$out"
check "and its read per item" "lib/reader.py:6: loop:" "$out"
plant python-fixed lib/reader.py <<'PY'
import gh_allowance
def branches(repo):
    return gh_allowance.run(["api", "--paginate", "repos/%s/branches" % repo])
PY
scan python-fixed
exits "a Python reader through gh_allowance passes" 0 "$rc" "$out"

plant python-reads-commands lib/reader_of_commands.py <<'PY'
def pages(command):
    return "--paginate" in command
PY
scan python-reads-commands
exits "a Python file that only looks for --paginate in a command passes" 0 "$rc" "$out"

# 7. Tests are not judged, and writes are not reads.
plant tests-and-writes tests/test-reader.sh <<'SH'
#!/usr/bin/env bash
for n in 1 2 3; do gh issue view "$n"; done
SH
scan tests-and-writes
exits "a test file is not judged" 0 "$rc" "$out"
plant writes tools/label-all.sh <<'SH'
#!/usr/bin/env bash
for n in 1 2 3; do gh issue edit "$n" --add-label x; done
SH
scan writes
exits "a write per item is not a bulk read" 0 "$rc" "$out"

# 8. What it cannot see is listed, never silently passed: TypeScript paging a listing.
plant unseen mods/reader.ts <<'TS'
const pages = await fetch(`https://api.github.com/repos/${repo}/issues?per_page=100`);
TS
out="$(python3 "$SCAN" "$WORK/unseen" --unseen 2>&1)"
check "--unseen lists a TypeScript reader the scan cannot judge" "mods/reader.ts" "$out"

# 9. The exemptions: each entry is Dan's, names its reason, and still names a read the scan would
#    report, so an entry whose line was rewritten or removed, or that never held such a read, fails
#    here rather than exempting nothing.
out="$(python3 "$SCAN" "$ROOT" --exemptions 2>&1)"; rc=$?
exits "every exemption still names a read the scan would report" 0 "$rc" "$out"
check "the lessons review's pull request view is exempt, with Dan's word" "payload/hooks/ai-review-on-pr.sh" "$out"
check "the merge line's switch read is exempt" "the merge line's switch, one read a merge" "$out"
check "and the merge line's sweep read" "the merge line's sweep, run by a merge" "$out"
check "each carries who decided it and when" "Dan, 2026-12-10, #4841" "$out"
check_eq_n(){ if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 (expected '$2', got '$3')"; fi; }
check_eq_n "exactly the three exemptions that exempt a read" 3 "$(printf '%s\n' "$out" | grep -c 'Dan, 2026-12-10, #4841')"
check_eq_n "two of them in the merge line's library, its two reads a merge makes" 2 "$(printf '%s\n' "$out" | grep -c '^payload/hooks/lib/merge-ahead.sh')"
# The single pull request modes of old-pull-requests.py run gh with its words built apart from it,
# which the scan does not see, so an entry for them exempted nothing: the decision is in that file.
check_not "no entry stands for a file whose reads the scan cannot report" "old-pull-requests.py" "$out"
plant exempt-idle payload/hooks/ai-review-on-pr.sh <<'SH'
#!/usr/bin/env bash
gh pr view --json state,baseRefName
SH
out="$(python3 "$SCAN" "$WORK/exempt-idle" --exemptions 2>&1)"; rc=$?
exits "an entry whose text is in the file on a line the scan reports nothing for fails" 1 "$rc" "$out"
check "and says the entry exempts nothing" "gh pr view --json state,baseRefName"$'\t'"one pr view per repository a push names, on the lessons review path the floor protects (Dan, 2026-12-10, #4841)"$'\t'"STALE: the scan reports no read on a line holding that text" "$out"
plant exempt-moved payload/hooks/ai-review-on-pr.sh <<'SH'
#!/usr/bin/env bash
for d in a b c; do
  gh pr view --json number
done
SH
scan exempt-moved
exits "an exemption exempts only its own line: another read per item in that file still fails" 1 "$rc" "$out"

# 10. The real repository: every bulk reader goes through the helper.
out="$(python3 "$SCAN" "$ROOT" 2>&1)"; rc=$?
exits "this repository has no bulk reader outside the helper" 0 "$rc" "$out"
out="$(python3 "$SCAN" "$ROOT" --unseen 2>&1)"
echo "Readers the scan cannot judge (TypeScript and JavaScript that page a GitHub listing):"
printf '%s\n' "${out:-  none}" | sed 's/^/  /'

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
