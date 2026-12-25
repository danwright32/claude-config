#!/usr/bin/env bash
# tools/memory_secrets.py: the check the memory backup runs beside gitleaks for a key written in a
# note without a word gitleaks looks for. A long random value is a key when the label nearest
# before it in its own sentence is a secret word, and passes when that label names an id, a hash or a
# public value, or when it has no label at all. A value of 6 or more characters is also a key when
# the note names it as a secret (a link part, a NAME=value line, a JSON or YAML field, an
# Authorization header), unless it is a placeholder, a reference, prose, plain words or public.
# Every other copy of a held value, in any note of the tree, is held with it, and a value a strip
# removed is remembered as a salted hash, so a note holding it again is held on any later pass.
# The cases are shapes measured in real notes on 2026-12-08, plus made up edges of each rule. The
# values are made when the suite runs, so no key shaped text is in the file.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/../payload/hooks/lib/wall-yardstick.sh" || { echo "FAIL: $HERE/../payload/hooks/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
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
# An all capitals placeholder joined by hyphens or underscores is plain words, each part letters
# with at most one digit before them. A part of digits, or with a digit inside, is a key's, and
# so is a run whose parts all have one length of 4 or more, which is a license key's shape.
note caps-placeholder   "open \`/?key=KEY-IN-1PASSWORD\` and set API_KEY=KEY_IN-1PASSWORD or TOKEN=YOUR-API-KEY"
note caps-digits        "KEY=$(printf '%s-%s-%s' ABCD 1234 EFGH)"
note caps-mixed         "API_KEY=$(printf '%s-%s-%s' AB3X 9QZ1 KM2P)"
note caps-license       "LICENSE_KEY=$(printf '%s-%s-%s-%s' XKQJW PLMNB TRDFG HZCVY)"
note caps-license-digit "LICENSE_KEY=$(printf '%s-%s-%s-%s' 2XKQJ 7PLMN 4TRDF 9HZCV)"

out="$(python3 -I "$TOOL" scan "$T" 2>&1)"; rc=$?
check "scan: exits 1 when a note holds a key ($out)" [ "$rc" -eq 1 ]
for n in shared-token engine-token api-key-header hardcoded old-token pass-param password public-elsewhere stripe-shape short-parts link-key assign-pass field-key header-bearer yaml-unquoted field-caps bearer-jwt dollar-pass star-pass lt-pass dots-pass canon-secret pwd-field yaml-passwd camel-pass caps-digits caps-mixed caps-license caps-license-digit; do
  check "scan: flags $n" has "$out" "-p/memory/$n.md"
done
for n in zone-id namespace anon-key auth-walled account folder run-id commit unlabeled env-var-name uuid words short md5 named-placeholders named-references named-code named-camel named-words named-public named-bypass caps-placeholder; do
  check "scan: passes $n" lacks "$out" "-p/memory/$n.md"
done
check "scan: prints each flagged note once, as a path inside the tree" [ "$(grep -c . <<< "$out")" -eq 29 ]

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
mkdir -p "$WORK/ro-state"
out="$(python3 -I "$TOOL" strip "$RO" 2026-12-08 --projects --removed "$WORK/ro-state/removed" 2>&1)"; rc=$?
chmod 755 "$RO/-p/memory"
check "strip: a note it cannot write exits 2, not 1 ($rc)" [ "$rc" -eq 2 ]
check "strip: and says so without a traceback" lacks "$out" "Traceback"
check "strip: the note it could not write still holds the value (control)" has "$(cat "$RO/-p/memory/n.md")" "$(hex 32 r)"
check "strip: the value is remembered before any note is written, so a strip that stops there still holds it" [ "$(grep -c -E '^[0-9a-f]{64}$' "$WORK/ro-state/removed" 2>/dev/null)" = 1 ]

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
check "rotate: one line per key" [ "$(grep -c . "$WORK/rotate.txt" 2>/dev/null)" -eq 30 ]

# Strip keeps every other byte: Windows line ends, a missing final newline, bytes that are not UTF-8.
B="$WORK/bytes"; mkdir -p "$B/-p/memory"
printf 'x\r\ntoken `%s`\r\nend \377' "$OURS" > "$B/-p/memory/crlf.md"
printf 'x\r\ntoken `<secret removed 2026-12-08>`\r\nend \377' > "$WORK/expected-crlf"
python3 -I "$TOOL" strip "$B" 2026-12-08 >/dev/null 2>&1
check "bytes: strip keeps line ends, the missing final newline and odd bytes exactly" cmp -s "$B/-p/memory/crlf.md" "$WORK/expected-crlf"

# Every other copy of a held value is held with it: on another line, in another note, bare or
# inside a longer run, under a label naming the original's.
Y="$WORK/copies"; mkdir -p "$Y/-p/memory" "$Y/-q/memory"
PW="$(mixed 12 c1)"
printf 'then run `psql -W %s -h db` to check\n' "$PW" > "$Y/-p/memory/a.md"
printf 'the login is %s! and nothing else\n' "$PW" > "$Y/-q/memory/b.md"
out="$(python3 -I "$TOOL" scan "$Y" 2>&1)"; rc=$?
check "copies: with nothing naming the value, both notes pass (control) ($out)" [ "$rc" -eq 0 ]
printf 'DB_PASSWORD=%s\nthen run `psql -W %s -h db` to check\n' "$PW" "$PW" > "$Y/-p/memory/a.md"
out="$(python3 -I "$TOOL" report "$Y" 2>&1)"; rc=$?
check "copies: report exits 1 ($out)" [ "$rc" -eq 1 ]
check "copies: the named value is listed under its own label" has "$out" "-p/memory/a.md:1: setting DB_PASSWORD"
check "copies: a bare copy on another line is listed as a copy of it" has "$out" "-p/memory/a.md:2: copy of setting DB_PASSWORD"
check "copies: a copy in another note is listed too" has "$out" "-q/memory/b.md:1: copy of setting DB_PASSWORD"
check "copies: three findings, the original counted once" [ "$(grep -c . <<< "$out")" -eq 3 ]
check "copies: report never prints the value" lacks "$out" "$PW"
out="$(python3 -I "$TOOL" scan "$Y" 2>&1)"
check "copies: scan holds the note that only holds a copy ($out)" has "$out" "-q/memory/b.md"
FP="$WORK/state"; mkdir -p "$FP"
out="$(python3 -I "$TOOL" strip "$Y" 2026-12-08 --rotate "$FP/rotate" --removed "$FP/removed" 2>&1)"; rc=$?
check "copies: strip exits 0 ($out)" [ "$rc" -eq 0 ]
check "copies: no note of the tree holds the value afterwards" [ -z "$(grep -rlF -- "$PW" "$Y")" ]
check "copies: the copy in a command is replaced where it stood" [ "$(sed -n 2p "$Y/-p/memory/a.md")" = 'then run `psql -W <secret removed 2026-12-08> -h db` to check' ]
check "copies: the copy in the other note is replaced, and the text after it kept" [ "$(cat "$Y/-q/memory/b.md")" = 'the login is <secret removed 2026-12-08>! and nothing else' ]
check "copies: the rotate record has a line for each" [ "$(grep -c . "$FP/rotate" 2>/dev/null)" -eq 3 ]
check "copies: the rotate record names the copy in the other note" has "$(cat "$FP/rotate" 2>/dev/null)" "-q/memory/b.md:1: copy of setting DB_PASSWORD"

# A copy inside a longer run of characters is found.
I="$WORK/inside"; mkdir -p "$I/-p/memory"
PW2="$(mixed 12 c2)"
printf 'ADMIN_PWD=%s\nurl https://user:%s@host/path and x%sy\n' "$PW2" "$PW2" "$PW2" > "$I/-p/memory/a.md"
out="$(python3 -I "$TOOL" report "$I" 2>&1)"
check "copies: two copies inside longer runs on one line are both listed ($out)" [ "$(grep -c 'a.md:2: copy of setting ADMIN_PWD' <<< "$out")" -eq 2 ]
python3 -I "$TOOL" strip "$I" 2026-12-08 >/dev/null 2>&1
check "copies: and both are replaced" [ "$(sed -n 2p "$I/-p/memory/a.md")" = 'url https://user:<secret removed 2026-12-08>@host/path and x<secret removed 2026-12-08>y' ]

# A value under 6 characters is never searched for: it would match inside ordinary words.
rm -f "$G/copy/-p/memory/m.md" "$G/real/-p/memory/m.md"
printf 'api GLV12 here\nand GLV12 again, bare\n' | tee "$G/copy/-p/memory/n.md" > "$G/real/-p/memory/n.md"
glreport "$G/copy/-p/memory/n.md" generic-api-key 1 GLV12
out="$(python3 -I "$TOOL" report "$G/real" --gitleaks "$G/report.json" --gitleaks-root "$G/copy" 2>&1)"
check "copies: a 5 character value is listed where gitleaks placed it ($out)" has "$out" "-p/memory/n.md:1: gitleaks generic-api-key"
check "copies: and nowhere else" [ "$(grep -c . <<< "$out")" -eq 1 ]
# A value gitleaks flags on one line is held on every other line it is written on.
printf 'api GLVALUE here\nand GLVALUE again, bare\n' | tee "$G/copy/-p/memory/n.md" > "$G/real/-p/memory/n.md"
glreport "$G/copy/-p/memory/n.md" generic-api-key 1 GLVALUE
out="$(python3 -I "$TOOL" report "$G/real" --gitleaks "$G/report.json" --gitleaks-root "$G/copy" 2>&1)"
check "copies: a copy of a value gitleaks flags is listed under its rule ($out)" has "$out" "-p/memory/n.md:2: copy of gitleaks generic-api-key"

# A value a strip removed is remembered as a salted hash, never as the value, so a note written
# later that holds it is held although nothing in that note names it.
perms(){ ls -l "$1" 2>/dev/null | cut -c1-10; }
check "remembered: the strip wrote a fingerprint file" [ -s "$FP/removed" ]
check "remembered: one line for the one value removed" [ "$(grep -c . "$FP/removed" 2>/dev/null)" -eq 1 ]
check "remembered: each line is a SHA-256 digest" [ -z "$(grep -v -E '^[0-9a-f]{64}$' "$FP/removed" 2>&1)" ]
check "remembered: the fingerprint file holds no value" [ -z "$(grep -F -- "$PW" "$FP/removed" 2>/dev/null)" ]
check "remembered: the salt file holds no value" [ -z "$(grep -aF -- "$PW" "$FP/removed.salt" 2>/dev/null)" ]
check "remembered: the salt is 16 bytes" [ "$(wc -c < "$FP/removed.salt" 2>/dev/null | tr -d ' ')" = 16 ]
check "remembered: the fingerprint file is mode 600 ($(perms "$FP/removed"))" [ "$(perms "$FP/removed")" = "-rw-------" ]
check "remembered: the salt file is mode 600 ($(perms "$FP/removed.salt"))" [ "$(perms "$FP/removed.salt")" = "-rw-------" ]
plain="$(python3 -I -c 'import hashlib,sys; print(hashlib.sha256(sys.argv[1].encode()).hexdigest())' "$PW")"
check "remembered: the digest is salted, not the value's own SHA-256" lacks "$(cat "$FP/removed" 2>/dev/null)" "$plain"
N="$WORK/later"; mkdir -p "$N/-p/memory"
printf -- '- `%s` (a test user)\n' "$PW" > "$N/-p/memory/new.md"
printf 'It ended in %s.\nand once as (%s).\n' "$PW" "$PW" > "$N/-p/memory/stop.md"
printf 'nothing remembered here, only ordinary words\n' > "$N/-p/memory/plain.md"
out="$(python3 -I "$TOOL" scan "$N" 2>&1)"; rc=$?
check "remembered: without the fingerprints the new notes pass (control) ($out)" [ "$rc" -eq 0 ]
out="$(python3 -I "$TOOL" scan "$N" --removed "$FP/removed" 2>&1)"; rc=$?
check "remembered: scan exits 1 on a new note holding a removed value ($out)" [ "$rc" -eq 1 ]
check "remembered: and names that note" has "$out" "-p/memory/new.md"
check "remembered: and the note where a full stop follows the value" has "$out" "-p/memory/stop.md"
check "remembered: and passes the note holding none" lacks "$out" "-p/memory/plain.md"
out="$(python3 -I "$TOOL" report "$N" --removed "$FP/removed" 2>&1)"
check "remembered: report labels it a copy of a removed key ($out)" has "$out" "-p/memory/new.md:1: copy of a removed key"
check "remembered: on each line it stands on" has "$out" "-p/memory/stop.md:2: copy of a removed key"
check "remembered: and never prints the value" lacks "$out" "$PW"
before_lines="$(grep -c . "$FP/removed" 2>/dev/null)"
out="$(python3 -I "$TOOL" strip "$N" 2026-12-09 --removed "$FP/removed" 2>&1)"; rc=$?
check "remembered: strip removes it ($out)" [ "$rc" -eq 0 ]
check "remembered: from every note" [ -z "$(grep -rlF -- "$PW" "$N")" ]
check "remembered: leaving the full stop after it" [ "$(sed -n 1p "$N/-p/memory/stop.md")" = 'It ended in <secret removed 2026-12-09>.' ]
check "remembered: a value already remembered is not written twice" [ "$(grep -c . "$FP/removed" 2>/dev/null)" = "$before_lines" ]
# A value ending in punctuation is remembered with and without it, so a full stop after it does
# not hide it.
PW3="$(mixed 12 c3)"
P3="$WORK/punct"; mkdir -p "$P3/-p/memory"
printf 'set PREVIEW_PASSWORD=%s! in the preview env\n' "$PW3" > "$P3/-p/memory/a.md"
python3 -I "$TOOL" strip "$P3" 2026-12-08 --removed "$FP/removed" >/dev/null 2>&1
printf 'the old one was %s!. Do not use it\n' "$PW3" > "$P3/-p/memory/b.md"
out="$(python3 -I "$TOOL" report "$P3" --removed "$FP/removed" 2>&1)"
check "remembered: a value ending in punctuation is held before a full stop ($out)" has "$out" "-p/memory/b.md:1: copy of a removed key"
check "remembered: the file still holds no value" [ -z "$(grep -F -- "$PW3" "$FP/removed" 2>/dev/null)" ]
# A plain word left when the punctuation is taken off a removed value is not remembered, since it
# stands in ordinary sentences. The value as it was written still is.
WORD=password
P4="$WORK/word"; mkdir -p "$P4/-p/memory" "$WORK/word-later/-p/memory"
printf 'ADMIN_PASSWORD=%s!\n' "$WORD" > "$P4/-p/memory/a.md"
before_lines="$(grep -c . "$FP/removed" 2>/dev/null)"
out="$(python3 -I "$TOOL" strip "$P4" 2026-12-08 --removed "$FP/removed" 2>&1)"
check "remembered: a word with punctuation after it is removed where a note names it ($out)" has "$out" "-p/memory/a.md:1: setting ADMIN_PASSWORD"
check "remembered: and remembered once, as it was written" [ "$(grep -c . "$FP/removed" 2>/dev/null)" = "$((before_lines + 1))" ]
printf 'Reset the %s from the admin page.\nThe %sless login and %s_hash column stay.\n' "$WORD" "$WORD" "$WORD" > "$WORK/word-later/-p/memory/prose.md"
cp "$WORK/word-later/-p/memory/prose.md" "$WORK/prose.before"
out="$(python3 -I "$TOOL" scan "$WORK/word-later" --removed "$FP/removed" 2>&1)"; rc=$?
check "remembered: the word alone, and inside longer words, passes in a later note ($out)" [ "$rc" -eq 0 ]
python3 -I "$TOOL" strip "$WORK/word-later" 2026-12-09 --removed "$FP/removed" >/dev/null 2>&1
check "remembered: and a strip leaves that note byte for byte" cmp -s "$WORK/word-later/-p/memory/prose.md" "$WORK/prose.before"
printf 'the old login was %s! then\n' "$WORD" > "$WORK/word-later/-p/memory/again.md"
out="$(python3 -I "$TOOL" report "$WORK/word-later" --removed "$FP/removed" 2>&1)"
check "remembered: the value as it was written is still held ($out)" has "$out" "-p/memory/again.md:1: copy of a removed key"
check "remembered: without holding the note that only uses the word" lacks "$out" "prose.md"

# A value of digits alone is a copy only as a whole number, never inside a longer one.
D="$WORK/digits"; mkdir -p "$D/-p/memory"
NUM="$(printf '%s%s' 2026 12)"
printf 'DB_PASS=%s\nrun started %s08T101500 and build 1%s4 passed\nthe pin is %s, alone\n' "$NUM" "$NUM" "$NUM" "$NUM" > "$D/-p/memory/a.md"
out="$(python3 -I "$TOOL" report "$D" 2>&1)"
check "copies: a value of digits is a copy where it stands as a whole number ($out)" has "$out" "-p/memory/a.md:3: copy of setting DB_PASS"
check "copies: and not inside a longer number" lacks "$out" "a.md:2:"
python3 -I "$TOOL" strip "$D" 2026-12-08 >/dev/null 2>&1
check "copies: so a strip leaves the longer numbers whole" [ "$(sed -n 2p "$D/-p/memory/a.md")" = "run started ${NUM}08T101500 and build 1${NUM}4 passed" ]

# No fingerprint file means nothing is remembered. One that cannot be read, or holds a line that is
# not a digest, or has lost its salt, is a failure in every mode, never an empty memory.
printf -- '- `%s` (a test user)\n' "$PW" > "$N/-p/memory/new.md"
out="$(python3 -I "$TOOL" scan "$N" --removed "$WORK/no-such-state/removed" 2>&1)"; rc=$?
check "remembered: a missing fingerprint file remembers nothing, exit 0 ($out)" [ "$rc" -eq 0 ]
check "remembered: and a scan makes neither file" [ ! -e "$WORK/no-such-state" ]
cp "$FP/removed" "$WORK/removed.good" 2>/dev/null
printf 'not a digest\n' >> "$FP/removed"
for m in scan report; do
  out="$(python3 -I "$TOOL" "$m" "$N" --removed "$FP/removed" 2>&1)"; rc=$?
  check "remembered: a malformed fingerprint file makes $m exit 2 ($out)" [ "$rc" -eq 2 ]
  check "remembered: and $m says so without a traceback" lacks "$out" "Traceback"
done
out="$(python3 -I "$TOOL" strip "$N" 2026-12-09 --removed "$FP/removed" 2>&1)"; rc=$?
check "remembered: a malformed fingerprint file makes strip exit 2 ($out)" [ "$rc" -eq 2 ]
check "remembered: and strip changes no note" has "$(cat "$N/-p/memory/new.md")" "$PW"
cp "$WORK/removed.good" "$FP/removed" 2>/dev/null
chmod 000 "$FP/removed"
out="$(python3 -I "$TOOL" scan "$N" --removed "$FP/removed" 2>&1)"; rc=$?
chmod 600 "$FP/removed"
check "remembered: an unreadable fingerprint file makes scan exit 2 ($out)" [ "$rc" -eq 2 ]
mv "$FP/removed.salt" "$WORK/salt.aside" 2>/dev/null
out="$(python3 -I "$TOOL" scan "$N" --removed "$FP/removed" 2>&1)"; rc=$?
check "remembered: digests whose salt is gone make scan exit 2 ($out)" [ "$rc" -eq 2 ]
out="$(python3 -I "$TOOL" strip "$N" 2026-12-09 --removed "$FP/removed" 2>&1)"; rc=$?
check "remembered: and strip exit 2, rather than make a new salt beside old digests ($out)" [ "$rc" -eq 2 ]
check "remembered: and no salt is made" [ ! -e "$FP/removed.salt" ]
printf 'short' > "$FP/removed.salt"
out="$(python3 -I "$TOOL" scan "$N" --removed "$FP/removed" 2>&1)"; rc=$?
check "remembered: a salt that is not 16 bytes makes scan exit 2 ($out)" [ "$rc" -eq 2 ]
rm -f "$FP/removed.salt"; mv "$WORK/salt.aside" "$FP/removed.salt" 2>/dev/null
out="$(python3 -I "$TOOL" scan "$N" --removed "$FP/removed" 2>&1)"; rc=$?
check "remembered: with both files back the note is held again ($out)" [ "$rc" -eq 1 ]

# A pasted blob is one long run on one line, and every pattern must read it in one pass.
L="$WORK/long"; mkdir -p "$L/-p/memory"
python3 -I -c 'print("blob " + "a" * 200000 + " end\nKEY=" + "a" * 5000 + "1\n" + "key" * 60000 + "\n" + "KEY" * 60000)' > "$L/-p/memory/blob.md"
wall_begin scan-long-blob
python3 -I "$TOOL" scan "$L" >/dev/null 2>&1; rc=$?
wall_within 5; sp=$?
check "speed: long runs, runs full of secret words and a 5,000 character named value scan in under 5 seconds of a quiet Mac's work ($WALL_SAID, rc $rc)" [ "$sp" -eq 0 -a "$rc" -eq 1 ]
# The same with values remembered, so every run of the blob is hashed against them.
check "speed: the fingerprint file used holds a digest (control)" [ "$(grep -c . "$FP/removed" 2>/dev/null)" -ge 1 ]
wall_begin scan-long-blob-removed
python3 -I "$TOOL" scan "$L" --removed "$FP/removed" >/dev/null 2>&1; rc=$?
wall_within 5; sp=$?
check "speed: and in under 5 seconds of a quiet Mac's work with removed values remembered ($WALL_SAID, rc $rc)" [ "$sp" -eq 0 -a "$rc" -eq 1 ]
# Many copies on one line are read, and replaced, in one pass over the line.
M="$WORK/many"; mkdir -p "$M/-p/memory"
PW4="$(mixed 12 c4)"
python3 -I -c 'import sys; print("DB_PASSWORD=" + sys.argv[1]); print(" ".join([sys.argv[1]] * 40000))' "$PW4" > "$M/-p/memory/a.md"
wall_begin report-40000-copies
python3 -I "$TOOL" report "$M" > "$WORK/many.out" 2>&1; rc=$?
wall_within 5; sp=$?
n="$(grep -c 'a.md:2: copy of setting DB_PASSWORD' "$WORK/many.out")"
check "speed: 40,000 copies on one line are each listed ($n, rc $rc)" [ "$n" -eq 40000 -a "$rc" -eq 1 ]
check "speed: in under 5 seconds of a quiet Mac's work ($WALL_SAID)" [ "$sp" -eq 0 ]
wall_begin strip-40000-copies
python3 -I "$TOOL" strip "$M" 2026-12-08 --removed "$FP/removed" >/dev/null 2>&1; rc=$?
wall_within 5; sp=$?
check "speed: and all replaced by a strip in under 5 seconds of a quiet Mac's work ($WALL_SAID, rc $rc)" [ "$sp" -eq 0 -a "$rc" -eq 0 -a "$(grep -c -F -- "$PW4" "$M/-p/memory/a.md")" -eq 0 ]
python3 -I -c 'import sys; print(" ".join([sys.argv[1]] * 40000))' "$PW4" > "$M/-p/memory/a.md"
wall_begin report-40000-removed
python3 -I "$TOOL" report "$M" --removed "$FP/removed" > "$WORK/many.out" 2>&1; rc=$?
wall_within 5; sp=$?
n="$(grep -c 'a.md:1: copy of a removed key' "$WORK/many.out")"
check "speed: 40,000 copies of a removed value on one line are each listed ($n, rc $rc)" [ "$n" -eq 40000 -a "$rc" -eq 1 ]
check "speed: in under 5 seconds of a quiet Mac's work too ($WALL_SAID)" [ "$sp" -eq 0 ]

printf 'SUITE-RESULT passed=%d failed=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
