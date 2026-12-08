#!/usr/bin/env bash
# tools/memory_secrets.py: the check the memory backup runs beside gitleaks for a key written in a
# note without a word gitleaks looks for. A long random value is a key when the label nearest
# before it in its own sentence is a secret word, and passes when that label names an id, a hash or a
# public value, or when it has no label at all. A value of 6 or more characters is also a key when
# the note names it as a secret (a link part, a NAME=value line, a JSON or YAML field, an
# Authorization header), unless it is a placeholder, a reference, prose, plain words or public.
# The cases are shapes measured in real notes on 2026-12-08, plus made up edges of each rule. The
# values are made when the suite runs, so no key shaped text is in the file.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$HERE/../tools/memory_secrets.py"
PAY="$HERE/../payload/hooks"
. "$PAY/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){ local name="$1"; shift; if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $name"; fi; }
has(){ grep -qF -- "$2" <<< "$1"; }
lacks(){ ! grep -qF -- "$2" <<< "$1"; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/memory-secrets.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"

# hex N word: N lowercase hex characters derived from word. mixed N word: N letters and digits in
# both cases, derived from word.
hex(){ python3 -I -c 'import hashlib,sys; print((hashlib.sha256(sys.argv[2].encode()).hexdigest()*4)[:int(sys.argv[1])])' "$1" "$2"; }
mixed(){ python3 -I -c '
import hashlib, sys
a = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
d = hashlib.sha512(sys.argv[2].encode()).digest() * 2
s = "".join(a[b % len(a)] for b in d[:int(sys.argv[1])])
print("Q7" + s[2:] if not (any(c.isupper() for c in s) and any(c.islower() for c in s) and any(c.isdigit() for c in s)) else s)
' "$1" "$2"; }

T="$WORK/tree"; mkdir -p "$T/-p/memory"
note(){ printf '%s\n' "$2" > "$T/-p/memory/$1.md"; }

# Secrets: the nearest label before the value is a secret word.
note shared-token   "Shared token generated this session: \`$(mixed 40 a)\` (must match in the script)"
note engine-token   "    - engineToken env vars: user added \`$(mixed 36 b)\` and more"
note api-key-header "The proxy forwards with \`X-API-Key: $(hex 32 c)\` to the endpoint"
note hardcoded      "Hardcoded: \`$(hex 32 d)\`"
note old-token      "The old token value \`$(hex 32 e)\` should be considered compromised"
note pass-param     "Read it from worker/thing.txt (pass \`$(hex 32 f)\`)."
note password       "password=$(mixed 28 g)"
# A word calling something else public earlier in the line, in another sentence, does not make this value public.
note public-elsewhere "Checked: the page is still 200 (public). Creds saved at \`worker/creds.txt\` (pass \`$(hex 32 s)\`). More later"
# Not secrets: an id label is nearer than any secret word, the value is public, or nothing labels it.
note zone-id        "My CF API token can see the zone (id $(hex 32 h)) but not the rest"
note namespace      "wrangler kv key get thing --namespace-id $(hex 32 i) --remote"
note anon-key       "**Publishable (anon) key:** \`$(mixed 46 j)\` safe to embed in front ends"
note auth-walled    "Reference sheet. Original (auth-walled): \`$(mixed 44 k)\`."
note account        "Work account \`$(hex 32 l)\`, where the script lives"
note folder         "**Folder ID:** \`$(mixed 33 m)\`"
note run-id         "Pipedream run $(mixed 27 n) failed"
note commit         "now answers version: \"$(hex 40 o)\" and the drift check"
note unlabeled      "- \`$(mixed 34 p)\` (a test user)"
# A name of several short underscore parts, two or more of them words, passes after a secret word.
note env-var-name   "    - engineToken env vars: user added \`Bidder_1A_rate_2B_APR_3C_Term4XYfinal\` and more"
note stripe-shape   "the live secret is sk_live_$(mixed 24 v) in the dashboard"
# Short underscore parts that mix in digits are a key's, not a name's.
note short-parts    "token \`$(mixed 4 w1)_$(mixed 4 w2)_$(mixed 4 w3)_$(mixed 4 w4)_$(mixed 4 w5)7\`"
note uuid           "originSessionId: $(python3 -I -c 'import uuid; print(uuid.uuid4())')"
note words          "a very long word like Supercalifragilisticexpialidocious01 or abcdefghijklmnopqrstuvwxyzabcdef"
note short          "token \`$(mixed 16 q)\`"
note md5            "the trial script, md5 \`$(hex 32 r)\`"
# A value the note names as a secret is a key at any length from 6 characters: a link part, a
# NAME=value line, a JSON or YAML field, an Authorization header.
note link-key       "Deployed; live test via \`/?key=$(mixed 16 x1)\` returns 200"
note assign-pass    "set PREVIEW_PASSWORD=$(mixed 12 x2)! in the preview env"
note field-key      "the config is { \"apiKey\": \"$(mixed 14 x3)\", \"region\": \"us\" }"
note header-bearer  "curl -H 'Authorization: Bearer $(mixed 20 x4)' the endpoint"
# Named, but not a value: placeholders, references, text, plain words and values under 6 characters.
note named-placeholders "Authorization: Bearer \${API_TOKEN}; TOKEN=\$(gh auth token); API_KEY=<your-key>; ?key=...; KEY=abc; DB_PASSWORD=<secret removed 2026-12-08>; SECRET_KEY=[secret-key]; KEY=sk_live_...; Authorization: Basic <base64>"
note named-references   "\"token\": \"process.env.TOKEN\", \"key\": \"https://example.com/path\", \"credential\": \"API Key Header\""
note named-code         "  access_token: accessToken,"
note named-camel        "\"token\": \"refreshAccessToken\""
note named-words        "create .dev.vars containing OFFBOARD_API_TOKEN=test-offboard-token and \"token_type\": \"Bearer\""
note named-public       "the browser gets NEXT_PUBLIC_SUPABASE_ANON_KEY=$(mixed 30 x5) and \"publishableKey\": \"$(mixed 20 x6)\""
note yaml-unquoted      "  password: $(mixed 10 y1)"
note field-caps         "env = { API_KEY: \"$(mixed 12 y2)\" }"
note bearer-jwt         "Authorization: Bearer eyJ$(mixed 30 z1).eyJ$(mixed 40 z2).Sg$(mixed 30 z3)"
note dollar-pass        "DB_PASSWORD=\$ecret$(mixed 8 z4)"
note star-pass          "ADMIN_PWD=Ab3*$(mixed 8 z5)"
note lt-pass            "DB_PASSWORD=<Ab3$(mixed 8 z6)"
note dots-pass          "API_KEY=Ab3...$(mixed 8 z7)"
note canon-secret       "CANONICAL_SECRET=$(mixed 12 z8) and REPUBLIC_KEY=$(mixed 12 z9)"
note pwd-field          "{ \"pwd\": \"$(mixed 10 w1)\" }"
note yaml-passwd        "passwd: $(mixed 10 w2)"
note camel-pass         "{ \"dbPass\": \"$(mixed 10 w3)\" }"
note named-bypass       "{ \"bypass\": \"$(mixed 10 w4)\", \"passage\": \"$(mixed 10 w5)\" }"

out="$(python3 -I "$TOOL" scan "$T" 2>&1)"; rc=$?
check "scan: exits 1 when a note holds a key ($out)" [ "$rc" -eq 1 ]
for n in shared-token engine-token api-key-header hardcoded old-token pass-param password public-elsewhere stripe-shape short-parts link-key assign-pass field-key header-bearer yaml-unquoted field-caps bearer-jwt dollar-pass star-pass lt-pass dots-pass canon-secret pwd-field yaml-passwd camel-pass; do
  check "scan: flags $n" has "$out" "-p/memory/$n.md"
done
for n in zone-id namespace anon-key auth-walled account folder run-id commit unlabeled env-var-name uuid words short md5 named-placeholders named-references named-code named-camel named-words named-public named-bypass; do
  check "scan: passes $n" lacks "$out" "-p/memory/$n.md"
done
check "scan: prints each flagged note once, as a path inside the tree" [ "$(grep -c . <<< "$out")" -eq 25 ]

# The report names where and why, never the value.
out="$(python3 -I "$TOOL" report "$T" 2>&1)"
check "report: names the line and the label ($out)" has "$out" "-p/memory/shared-token.md:1: token"
check "report: never prints a value" lacks "$out" "$(mixed 40 a)"
check "report: never prints a value, hex either" lacks "$out" "$(hex 32 c)"

# A clean tree exits 0 and prints nothing.
C="$WORK/clean"; mkdir -p "$C/-p/memory"; printf 'nothing here\n' > "$C/-p/memory/a.md"
out="$(python3 -I "$TOOL" scan "$C" 2>&1)"; rc=$?
check "scan: a clean tree exits 0" [ "$rc" -eq 0 ]
check "scan: and prints nothing" [ -z "$out" ]

# A tree that cannot be read is a failure, never a pass.
out="$(python3 -I "$TOOL" scan "$WORK/no-such-tree" 2>&1)"; rc=$?
check "scan: a missing tree exits 2 ($out)" [ "$rc" -eq 2 ]
chmod 000 "$C/-p/memory/a.md"
out="$(python3 -I "$TOOL" scan "$C" 2>&1)"; rc=$?
chmod 644 "$C/-p/memory/a.md"
check "scan: an unreadable note exits 2, never passes ($out)" [ "$rc" -eq 2 ]

# strip replaces only the flagged values, in place, and keeps every other byte.
S="$WORK/strip"; cp -R "$T" "$S"
before_zone="$(cat "$S/-p/memory/zone-id.md")"
out="$(python3 -I "$TOOL" strip "$S" 2026-12-08 2>&1)"; rc=$?
check "strip: exits 0 ($out)" [ "$rc" -eq 0 ]
check "strip: the value is gone from the note" lacks "$(cat "$S/-p/memory/shared-token.md")" "$(mixed 40 a)"
check "strip: a placeholder says what was there and when" [ "$(cat "$S/-p/memory/shared-token.md")" = "Shared token generated this session: \`<secret removed 2026-12-08>\` (must match in the script)" ]
check "strip: a note it passes is left byte for byte" [ "$(cat "$S/-p/memory/zone-id.md")" = "$before_zone" ]
check "strip: prints what it removed, by line and label, without the value" has "$out" "-p/memory/api-key-header.md:1: x-api-key"
check "strip: and never the value" lacks "$out" "$(hex 32 c)"
out="$(python3 -I "$TOOL" scan "$S" 2>&1)"; rc=$?
check "strip: the tree it leaves scans clean ($out)" [ "$rc" -eq 0 ]

# gitleaks' findings join the module's own. A report it cannot place is a failure, never a pass.
G="$WORK/gl"; mkdir -p "$G/copy/-p/memory" "$G/real/-p/memory"
OURS="$(mixed 40 t)"
printf 'one\nShared token generated: `%s`, and plain GLVALUE here\n' "$OURS" | tee "$G/copy/-p/memory/n.md" > "$G/real/-p/memory/n.md"
glreport(){ printf '[{"File": "%s", "RuleID": "%s", "StartLine": %s, "Secret": "%s"}]\n' "$1" "$2" "$3" "$4" > "$G/report.json"; }
glreport "$G/copy/-p/memory/n.md" generic-api-key 2 GLVALUE
out="$(python3 -I "$TOOL" report "$G/real" --gitleaks "$G/report.json" --gitleaks-root "$G/copy" 2>&1)"; rc=$?
check "gitleaks: its finding is reported by line and rule ($out)" has "$out" "-p/memory/n.md:2: gitleaks generic-api-key"
check "gitleaks: beside the module's own on the same line" has "$out" "-p/memory/n.md:2: token"
check "gitleaks: exits 1" [ "$rc" -eq 1 ]
python3 -I "$TOOL" strip "$G/real" 2026-12-08 --gitleaks "$G/report.json" --gitleaks-root "$G/copy" >/dev/null 2>&1
check "gitleaks: strip removes both values on the line" [ "$(sed -n 2p "$G/real/-p/memory/n.md")" = 'Shared token generated: `<secret removed 2026-12-08>`, and plain <secret removed 2026-12-08> here' ]

# A gitleaks value lying across one of the module's own becomes one replacement.
printf 'token `%s`\n' "$OURS" | tee "$G/copy/-p/memory/n.md" > "$G/real/-p/memory/n.md"
glreport "$G/copy/-p/memory/n.md" generic-api-key 1 "token \`${OURS:0:10}"
python3 -I "$TOOL" strip "$G/real" 2026-12-08 --gitleaks "$G/report.json" --gitleaks-root "$G/copy" >/dev/null 2>&1
check "gitleaks: overlapping findings leave no part of either value" [ "$(cat "$G/real/-p/memory/n.md")" = '<secret removed 2026-12-08>`' ]

printf 'one\nplain GLVALUE here\n' | tee "$G/copy/-p/memory/n.md" > "$G/real/-p/memory/n.md"
glreport "$G/copy/-p/memory/n.md" generic-api-key 1 GLVALUE
out="$(python3 -I "$TOOL" strip "$G/real" 2026-12-08 --gitleaks "$G/report.json" --gitleaks-root "$G/copy" 2>&1)"; rc=$?
check "gitleaks: a value not on the line it names is left, and strip exits 1 ($out)" [ "$rc" -eq 1 ]
check "gitleaks: and that line is not changed" [ "$(cat "$G/real/-p/memory/n.md")" = "$(printf 'one\nplain GLVALUE here')" ]
glreport "$G/copy/-p/memory/elsewhere.md" generic-api-key 1 GLVALUE
out="$(python3 -I "$TOOL" report "$G/real" --gitleaks "$G/report.json" --gitleaks-root "$G/copy" 2>&1)"; rc=$?
check "gitleaks: a finding in a note the module did not read exits 2 ($out)" [ "$rc" -eq 2 ]
glreport "/somewhere/else/n.md" generic-api-key 1 GLVALUE
out="$(python3 -I "$TOOL" report "$G/real" --gitleaks "$G/report.json" --gitleaks-root "$G/copy" 2>&1)"; rc=$?
check "gitleaks: a finding outside the copy it scanned exits 2 ($out)" [ "$rc" -eq 2 ]
printf 'not json' > "$G/report.json"
out="$(python3 -I "$TOOL" report "$G/real" --gitleaks "$G/report.json" --gitleaks-root "$G/copy" 2>&1)"; rc=$?
check "gitleaks: a report that is not JSON exits 2 ($out)" [ "$rc" -eq 2 ]
printf '[1]' > "$G/report.json"
out="$(python3 -I "$TOOL" report "$G/real" --gitleaks "$G/report.json" --gitleaks-root "$G/copy" 2>&1)"; rc=$?
check "gitleaks: a report whose findings are not objects exits 2, not 1 ($out)" [ "$rc" -eq 2 ]
check "gitleaks: and says so without a traceback" lacks "$out" "Traceback"
# 1 is this tool's answer for a key found, so a failure to write a note must never end in it.
RO="$WORK/readonly"; mkdir -p "$RO/-p/memory"
printf 'token %s\n' "$(hex 32 r)" > "$RO/-p/memory/n.md"
chmod 555 "$RO/-p/memory"
out="$(python3 -I "$TOOL" strip "$RO" 2026-12-08 --projects 2>&1)"; rc=$?
chmod 755 "$RO/-p/memory"
check "strip: a note it cannot write exits 2, not 1 ($rc)" [ "$rc" -eq 2 ]
check "strip: and says so without a traceback" lacks "$out" "Traceback"

# A key ending its sentence is still a key; a value running on into a file name or a path is not one.
E="$WORK/end"; mkdir -p "$E/-p/memory"
printf 'The token is %s.\n' "$(mixed 40 u)" > "$E/-p/memory/full-stop.md"
printf 'The token file is %s.json on disk\n' "$(hex 32 v)" > "$E/-p/memory/file-name.md"
out="$(python3 -I "$TOOL" scan "$E" 2>&1)"
check "end: a key followed by a full stop is flagged ($out)" has "$out" "-p/memory/full-stop.md"
check "end: a value running on into a file name is not" lacks "$out" "-p/memory/file-name.md"

# Every copy of a value gitleaks flags on a line is stripped, not only the first.
mkdir -p "$G/copy/-p/memory" "$G/real/-p/memory"; rm -f "$G/copy/-p/memory/elsewhere.md"
printf 'a GLVALUE and GLVALUE again\n' | tee "$G/copy/-p/memory/n.md" > "$G/real/-p/memory/n.md"
glreport "$G/copy/-p/memory/n.md" generic-api-key 1 GLVALUE
out="$(python3 -I "$TOOL" strip "$G/real" 2026-12-08 --gitleaks "$G/report.json" --gitleaks-root "$G/copy" 2>&1)"; rc=$?
check "twice: strip exits 0 ($out)" [ "$rc" -eq 0 ]
check "twice: both copies are gone" [ "$(cat "$G/real/-p/memory/n.md")" = 'a <secret removed 2026-12-08> and <secret removed 2026-12-08> again' ]

# A finding gitleaks cannot place on its line (a key spread over lines, a value it decoded) is left
# for a hand edit and named, and never stops the other notes being stripped.
printf 'token `%s`\n' "$OURS" | tee "$G/copy/-p/memory/m.md" > "$G/real/-p/memory/m.md"
printf 'one\nplain text\n' | tee "$G/copy/-p/memory/n.md" > "$G/real/-p/memory/n.md"
glreport "$G/copy/-p/memory/n.md" private-key 2 "NOT-ON-THE-LINE"
out="$(python3 -I "$TOOL" report "$G/real" --gitleaks "$G/report.json" --gitleaks-root "$G/copy" 2>&1)"; rc=$?
check "unplaced: report exits 1, never 2 ($out)" [ "$rc" -eq 1 ]
check "unplaced: report names it for a hand edit" has "$out" "-p/memory/n.md:2: gitleaks private-key (edit by hand)"
out="$(python3 -I "$TOOL" strip "$G/real" 2026-12-08 --gitleaks "$G/report.json" --gitleaks-root "$G/copy" 2>&1)"; rc=$?
check "unplaced: strip exits 1, since a key is left ($out)" [ "$rc" -eq 1 ]
check "unplaced: strip still strips the other note" [ "$(cat "$G/real/-p/memory/m.md")" = 'token `<secret removed 2026-12-08>`' ]
check "unplaced: and names what is left for a hand edit" has "$out" "-p/memory/n.md:2: gitleaks private-key (edit by hand)"

# The rotate record is written before any note changes, so a strip that stops partway still lists
# every key it took out.
R="$WORK/rot"; cp -R "$T" "$R"; rm -f "$WORK/rotate.txt"
python3 -I "$TOOL" strip "$R" 2026-12-08 --rotate "$WORK/rotate.txt" >/dev/null 2>&1
check "rotate: the record lists each key removed" has "$(cat "$WORK/rotate.txt" 2>/dev/null)" "-p/memory/shared-token.md:1: token"
check "rotate: one line per key" [ "$(grep -c . "$WORK/rotate.txt" 2>/dev/null)" -eq 26 ]

# Strip keeps every other byte: Windows line ends, a missing final newline, bytes that are not UTF-8.
B="$WORK/bytes"; mkdir -p "$B/-p/memory"
printf 'x\r\ntoken `%s`\r\nend \377' "$OURS" > "$B/-p/memory/crlf.md"
printf 'x\r\ntoken `<secret removed 2026-12-08>`\r\nend \377' > "$WORK/expected-crlf"
python3 -I "$TOOL" strip "$B" 2026-12-08 >/dev/null 2>&1
check "bytes: strip keeps line ends, the missing final newline and odd bytes exactly" cmp -s "$B/-p/memory/crlf.md" "$WORK/expected-crlf"

# A pasted blob is one long run on one line, and every pattern must read it in one pass.
L="$WORK/long"; mkdir -p "$L/-p/memory"
python3 -I -c 'print("blob " + "a" * 200000 + " end\nKEY=" + "a" * 5000 + "1\n" + "key" * 60000 + "\n" + "KEY" * 60000)' > "$L/-p/memory/blob.md"
t0=$(date +%s)
python3 -I "$TOOL" scan "$L" >/dev/null 2>&1; rc=$?
t1=$(date +%s)
check "speed: long runs, runs full of secret words and a 5,000 character named value scan in under 5 seconds ($((t1 - t0))s, rc $rc)" [ $((t1 - t0)) -lt 5 -a "$rc" -eq 1 ]

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
