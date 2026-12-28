#!/usr/bin/env bash
# Tests for lib/review-redact.sed, the one redactor, run through ar_redact as every caller runs it.
#
# Each shape row plants a made up secret in the place a command or a finding would hold it and
# checks that no part of it comes back. Each keep row checks that text holding no secret comes back
# byte for byte, and with the same number of lines, which the allow rule sweep
# (lib/local-allow-rules.py) relies on to pair each rule with its answer. Every value here is fake.
# The sync's secret scan reads this file like any other it publishes, and a fixture written so the
# scan cannot see it is an exception to the scan nobody reviewed (claude-config#1125). So each
# made up secret is one the scan accepts as it is written, shorter than the shortest value it
# refuses, or is made when the suite runs: a key ssh-keygen makes, and values cut from a hash.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMMON="$DIR/lib/ai-review-common.sh"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
redact(){ printf '%s\n' "$1" | bash -c '. "$1" && ar_redact' _ "$COMMON"; }
# gone <label> <text> <secret part>...: every secret part is absent from what comes back, and the
# text comes back with as many lines as it went in with.
gone(){
  local label="$1" text="$2" out part left=""
  shift 2
  out="$(redact "$text")"
  for part in "$@"; do
    case "$out" in *"$part"*) left="$left $part" ;; esac
  done
  if [ -n "$left" ]; then
    check "$label" "left in: ${left# }; came back: ${out:0:200}"
  elif [ "$(printf '%s\n' "$out" | wc -l)" -ne "$(printf '%s\n' "$text" | wc -l)" ]; then
    check "$label" "the line count changed: $(printf '%s\n' "$out" | wc -l | tr -d ' ') from $(printf '%s\n' "$text" | wc -l | tr -d ' ')"
  else
    check "$label" ok
  fi
}
kept(){ # kept <label> <text>: comes back exactly
  local out
  out="$(redact "$2")"
  [ "$out" = "$2" ] && check "$1" ok || check "$1" "came back: $out"
}
back(){ # back <label> <text> <want>: comes back as exactly the wanted text
  local out
  out="$(redact "$2")"
  [ "$out" = "$3" ] && check "$1" ok || check "$1" "came back: $out"
}
# alone <label> <line> <next line> <secret part>: a line ending in a continuation, with no key cut
# by it, comes back as the two lines would each alone, and the secret is gone.
alone(){
  local out want
  out="$(redact "$2"$'\n'"$3")"
  want="$(redact "$2")"$'\n'"$(redact "$3")"
  if [ "$out" != "$want" ]; then
    check "$1" "came back: ${out:0:200}; each line alone: ${want:0:200}"
  else
    case "$out" in *"$4"*) check "$1" "left in: $4" ;; *) check "$1" ok ;; esac
  fi
}

made(){ # made <seed> <length>: letters and digits cut from a hash of the seed, the same every run
  printf '%s' "$1" | shasum -a 256 | cut -c1-64 | base64 | tr -d '=+/\n' | cut -c1-"$2"
}
KEYD="$(mktemp -d "${TMPDIR:-/tmp}/review-redact-key.XXXXXX")"
ssh-keygen -q -t ecdsa -m PEM -N '' -C '' -f "$KEYD/made.pem" >/dev/null 2>&1
KEY_TEXT="$(cat "$KEYD/made.pem" 2>/dev/null)"
rm -rf "$KEYD"
FORTY="$(made 'review-redact forty' 38)"
echo "review-redact: shapes a command or a finding can hold a secret in"
gone "a short password in an environment assignment" "PGPASSWORD=hunter2pw psql -c 'select 1'" "hunter2pw"
gone "a long value under a name the list does not hold" "export DB_PASS=Tr0ub4dor-long-value-FAKE0123; echo x" "Tr0ub4dor"
gone "a quoted passphrase of several words, every word" 'PASSPHRASE="correct horse battery staple" gpg --decrypt x' "correct" "horse" "battery" "staple"
gone "a password inside an address" "curl https://deploy:S3cr3tPassw0rdFAKE@example.invalid/x" "S3cr3tPassw0rdFAKE"
gone "a password after curl -u" "curl -u admin:S3cr3tPassw0rdFAKE https://example.invalid/x" "S3cr3tPassw0rdFAKE"
if [ -n "$KEY_TEXT" ]; then
  # Every line of the key's body is a part that must be gone.
  gone "a private key block in a heredoc" "cat > key.pem <<'EOF'
$KEY_TEXT
EOF" $(printf '%s\n' "$KEY_TEXT" | sed '1d;$d')
else
  check "a private key block in a heredoc" "ssh-keygen made no key, so nothing was planted"
fi
gone "a 40 character key holding a slash" "AWS_SECRET_ACCESS_KEY=${FORTY:0:13}/${FORTY:13:7}/${FORTY:20:18} aws s3 ls" "${FORTY:0:13}" "${FORTY:20:18}"
gone "32 hex characters in a header of another name" "curl -H 'X-Auth: 0123456789abcdef0123456789abcdef' https://example.invalid" "0123456789abcdef0123456789abcdef"
gone "a key in a query string" "curl 'https://example.invalid/v1?key=key-FAKE0123fake' > out" "key-FAKE0123fake"
gone "a short password in a JSON body" "curl -d '{\"password\":\"hunter2pw\"}' https://example.invalid" "hunter2pw"
gone "a token in an Authorization header with no scheme" "curl -H 'Authorization: Zz9FAKEfake0123yY8xX7wW6' https://example.invalid" "Zz9FAKEfake0123yY8xX7wW6"
gone "a known token split by a line continuation" "curl -H 'Authorization: token ghp_FAKEfake01\\
23456789abcdFAKE' https://example.invalid" "ghp_FAKEfake01" "23456789abcdFAKE"
gone "a known token cut after its sixteenth character" "curl -H 'Authorization: token ghp_FAKEfake01234567\\
789abcdFAKEtail' https://example.invalid" "ghp_FAKEfake01234567" "789abcdFAKEtail"
gone "a secret word that starts the name" "SECRET_KEY_BASE=FAKEfake0123456789 rails server" "FAKEfake0123456789"
gone "a password after curl -u, other flags before it" "curl -s -X POST -u admin:S3cr3tPassw0rdFAKE https://example.invalid/x" "S3cr3tPassw0rdFAKE"

echo "review-redact: a continuation after a word holding a token's start"
alone "task- then a password" 'run --task-id\' 'password=hunter2hunter2hunter2' "hunter2hunter2"
alone "disk- then a Bearer token" 'mount /dev/disk-\' 'Bearer FAKEfake0123456789tokenvalue' "FAKEfake0123456789"
alone "task- then --token" 'run --task-\' '--token FAKEfake0123456789tokenvalue' "FAKEfake0123456789"
alone "disk- then api_key:" 'ls disk-\' 'api_key: FAKEfake0123tokenvalue' "FAKEfake0123"

echo "review-redact: text with no secret comes back as it went in"
kept "a variable standing for a password" 'PGPASSWORD=$PGPASS psql; export DB_PASS="$(cat ~/.pass)"'
kept "a path after a key name" 'SSH_KEY=~/.ssh/id_ed25519 KEYCHAIN_PATH=/Library/Keychains/System.keychain'
kept "a short flag value after a key name" 'SKIP_KEY_CHECK=1 git push'
kept "an address with no password" 'curl https://user@example.invalid/x https://example.invalid/a:b'
kept "a git remote" 'git@github.com:owner/repo.git'
kept "curl -u with variables" 'curl -u "$USER:$PASS" https://example.invalid'
kept "a header that names no key" "curl -H 'X-Request-Id: 01234567890123456789' -H 'Author: someone-with-a-long-name'"
kept "a query string with no key" "curl 'https://example.invalid/v1?page=2&sort=created_at_descending'"
kept "a JSON field naming a type, not a value" '{"password": "string", "token": "string"}'
kept "a line continuation with no secret" 'git log --oneline \
  -- payload/hooks'
kept "a commit id and a long plain name" 'at 4dbee97a1c2e3f4a5b6c7d8e9f00112233445566 run_every_hook_against_its_own_suite_now'
if [ -n "$KEY_TEXT" ]; then
  kept "a private key header with no key under it" "$(printf '%s\n' "$KEY_TEXT" | sed -n '1p;$p')"
else
  check "a private key header with no key under it" "ssh-keygen made no key, so no header was planted"
fi
kept "git config given through the environment" 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.fsmonitor GIT_CONFIG_VALUE_0=false git status'
kept "names holding AUTHOR, PASSED, KEYBOARD and a plural" 'GIT_AUTHOR_DATE=2026-12-16T19:00:00 PASSED=123456 KEYBOARD_LAYOUT=dvorak-layout MAX_TOKENS=100000 API_KEYS=present'
kept "PASS inside a name, not its end" 'ARCH_PASS_TODAY=yes-it-did BYPASSED_ROUTES_SINCE=yesterday'
kept "date -u and other commands whose -u is no user" "date -u +%Y-%m-%dT%H:%M:%SZ; docker run -u 1000:1000 image; sort -u a:b"
kept "code with key before a colon" 'key: keyOf(identifierName, agentName)'
kept "a label ending in Key" 'defaults.set(value, forKey: someVeryLongIdentifierName)'
kept "a shell default after key" 'echo "${key:-default_value_that_is_long}"'
kept "a workflow cache key" '          key: shared-playwright-cache-${{ runner.os }}-${{ hashFiles(x) }}'
kept "a property path after key" '    dispatchEvent(new KeyboardEvent("keydown", { key: event.data.drKeyName, bubbles: true }));'
kept "a pattern after a key name" "HOOKS_KEY_ANY_CASE='[hH][oO][oO][kK][sS][pP][aA][tT][hH]'"
kept "a time to live after TOKEN" 'TOKEN_TTL=604800 node server.js'
kept "a length after KEY and after PASSWORD" 'KEY_LENGTH=123456 PASSWORD_MIN_LENGTH=123456 openssl genrsa'
kept "a name ending in BYPASS" 'ALLOW_BYPASS=enabled FAKE_CAN_BYPASS=yes123 tool apply'
kept "NOAUTH" "NOAUTH='no-login-needed-here' run"
kept "COMPASS" 'COMPASS=northwest sail'
kept "a date format after -u inside a curl command" 'curl -s https://example.invalid -o "out-$(date -u +%H:%M:%S)"'
kept "a workflow cache key of plain words" '          key: claude-config-cold-drift-main-none'
kept "a cache key of plain words with a version in it" '      key: node-modules-cache-v1-linux'
kept "plain words after cache-key" 'cache-key: build-output-directory-linux'

echo "review-redact: the names and values beside those still hold a secret"
gone "PASS glued to a prefix" "SSHPASS=hunter2pw sshpass -e ssh host" "hunter2pw"
gone "AUTH as a whole part, and glued to a prefix" "BASIC_AUTH=admin:FAKEfake0123 GITHUB_OAUTH=FAKEfake4567 run" "FAKEfake0123" "FAKEfake4567"
gone "a secret word and then a part that is no measure" "API_KEY_PROD=FAKEfake0123 TOKEN_TTL=604800 node x" "FAKEfake0123"
gone "a password after curl -u, the user holding a plus" "curl -u user+tag:S3cr3tPassw0rdFAKE https://example.invalid/x" "S3cr3tPassw0rdFAKE"
gone "a password after curl -u, the user holding a percent sign" "curl -u 50%off:S3cr3tPassw0rdFAKE https://example.invalid/x" "S3cr3tPassw0rdFAKE"
gone "a key header whose value is no plain words" "curl -H 'Ocp-Apim-Subscription-Key: 0123456789abcdef0123456789abcdef' https://example.invalid" "0123456789abcdef"
gone "a key header whose value is hyphened but no plain words" "X-Auth: $(printf '%s-%s-%s-%s-%s' 0f1e2d3c 4b5a 6978 8796 a5b4c3d2e1f0)" "4b5a-6978-8796"

# The line after a continuation is read by every rule before its first word is taken for the tail
# of a cut token. Each row puts a shape another rule hides on the line after a key, a cut key, a
# [REDACTED] or a word that only starts like a key, glued to the backslash.
echo "review-redact: a secret on the line after a key glued to a continuation"
NEXT_VALUE="FAKEfake0123tokenvalue"
for head in "whole key|deploy --from ghp_FAKEfake01234567" "cut key|echo ghp_FAKEfake01" \
  "[REDACTED]|see the log: token [REDACTED]" "/sk-notes|ls /sk-notes" "my_sk-thing|z my_sk-thing" \
  "ghs_helper|run ghs_helper" "AKIAXYZ|z AKIAXYZ"; do
  for indent in "" "  "; do
    for next in "Bearer $NEXT_VALUE" "--token $NEXT_VALUE" "--secret $NEXT_VALUE" "--password $NEXT_VALUE --yes" \
      "--auth $NEXT_VALUE" "--api-key $NEXT_VALUE" "password = $NEXT_VALUE" "password : $NEXT_VALUE" \
      "password\": \"$NEXT_VALUE\""; do
      gone "${head%%|*}, then ${indent:+indented }${next%%FAKE*}a value" "${head#*|}\\"$'\n'"$indent$next" "FAKEfake0123" "tokenvalue"
    done
  done
done
gone "a three line command, the key in the middle" "curl https://example.invalid/hook/xoxb-FAKEfak01\\
  --token FAKEfake0123456789tokenvalue\\
  --data @body.json" "FAKEfak01" "FAKEfake0123456789"
kept "a last line that ends in a continuation" 'git log --oneline \
  -- payload/hooks \'
gone "a last line that ends in a key glued to a continuation" 'echo one
echo ghp_FAKEfake01234567\' "FAKEfake01234567"
back "a cut is remembered for one line: the lines after the tail's keep their first words" 'echo ghp_FAKEfake01\
234567tailFAKE and more
third line stays whole
  fourth line too' 'echo [REDACTED]\
[REDACTED] and more
third line stays whole
  fourth line too'
back "a blank line after a cut token ends the cut" 'echo ghp_FAKEfake01\

third line stays whole' 'echo [REDACTED]\

third line stays whole'
gone "a cut token's tail with a colon straight after it" 'git clone https://ghp_FAKEfake01\
234567tailFAKE:x-oauth-basic@github.com/o/r' "234567tailFAKE"
gone "a cut token's tail with an equals sign straight after it" 'echo sk-FAKEfake01\
234567tailFAKE== | base64 -d' "234567tailFAKE"
gone "a cut token's tail with a harmless value after its equals sign" 'echo ghp_FAKEfake01\
234567tailFAKE=plain' "234567tailFAKE"
back "after a cut token, a name whose value a rule hid stays" 'run ghp_FAKEfake01\
password=hunter2hunter2hunter2 next' 'run [REDACTED]\
password=[REDACTED] next'
back "after a cut token, a header name whose value a rule hid stays" 'run ghp_FAKEfake01\
token: FAKEfake0123tokenvalue' 'run [REDACTED]\
token: [REDACTED]'

# The review's pairs (claude-config#5148, review 3): a first line ending glued to a backslash and
# a second line holding a made up value, through the rules as they were before #5148 (the fixture,
# main's file byte for byte) and through the rules now. A value the old rules hid must stay hidden.
echo "review-redact: nothing the rules before #5148 hid comes back, over the review's pairs"
BEFORE="$DIR/review-redact-fixtures/before-5148.sed"
PV="$(made 'review-redact pair value' 24)"    # the value planted on the second line
PVR="$(printf '%s' "$PV" | rev)"              # the same value backwards, as the JWT row holds it
PK="$(made 'review-redact pair key' 24)"      # the body of the key on the first line
AKB="$(printf 'review-redact access key' | shasum -a 256 | cut -c1-16 | tr a-f A-F)"
JH="$(printf '{"alg":"HS256"}' | base64 | tr -d '=')"            # a token's first two parts, as
JP="$(printf '{"sub":"1234567890"}' | base64 | tr -d '=')"       # one is made
B='\'
T="$(printf '\t')"
heads_a=(
  "export GH=ghp_${PK}${B}" "tool --api-key sk-${PK}${B}" "echo ghp_${PK:0:8}${B}" "echo sk-${B}"
  "curl -H 'Authorization: Bearer ${PK}'${B}" "curl -H Authorization:Bearer${B} ${PK}${B}" "cli --token ${PK}${B}"
  "cli password=${PK}${B}" "curl https://user:${PK}@x.invalid/p?key=${PK}${B}" "DB_PASS=${PK:0:10}${B}"
  "see the log: token [REDACTED]${B}" "export GH=ghp_${PK} ${B}" "npx run --task-id${B}" "echo one${B}"
)
nexts_a=(
  "Bearer ${PV}" "  Bearer ${PV}" "--token ${PV}" "  --token ${PV}" "--api-key ${PV}" "  --password ${PV}" "  --auth ${PV}"
  "password = ${PV}" "token : ${PV}" "password=${PV}" "api_key: ${PV}" "${JH}.eyJzdWIiOi${PV}.Sg${PVR}"
  "password\": \"${PV}\"" "sk_live_${PK}.${PV}" "  -H 'Authorization: Bearer ${PV}'" "DB_PASS=${PV:0:10}"
  "export DB_PASS=${PV:0:10}" "curl -u user:${PV} https://x.invalid" "X-Auth: ${PV}" "https://x.invalid/v1?token=${PV}"
  "ghp_${PV}" "Ab1${PV}cD2eF3gH4iJ5k" "${PV:0:22}' https://x.invalid"
)
heads_c=(
  "gh auth login --with-token <<< ghp_${PK}${B}" "stripe login sk_live_${PK}${B}"
  "call ${JH}.${JP}.${PK}${B}" "wrangler Ab1${PK}cD2eF3gH4iJ5k${B}" "post xoxb-${PK}${B}"
  "aws AKIA${AKB}${B}" "git clone https://ghp_${PK}@github.com/o/r${B}" "echo 'ghp_${PK}'${B}" "echo ghp_${PK} ${B}"
  "ls /sk-notes${B}" "run ghs_helper${B}"
)
nexts_c=(
  "Bearer ${PV}" "  bearer ${PV}" "--token ${PV}" "  --secret ${PV}" "  --api_key '${PV}'" "password = ${PV}" "secret : ${PV}"
  "token${T}= ${PV}" "apikey   = \"${PV}\"" "TOKEN = ${PV}" "password: ${PV}" "password=${PV}"
  "  -H 'Authorization: Bearer ${PV}'" "&& curl -H 'Authorization: Bearer ${PV}' u" "  export GH_TOKEN=${PV}" "| tee token=${PV}"
  "echo --token ${PV}" "x-api-key ${PV}"
)
PAIRS="$(mktemp -d "${TMPDIR:-/tmp}/review-redact-pairs.XXXXXX")"
for h in "${heads_a[@]}"; do for n in "${nexts_a[@]}"; do printf '%s\n%s\ntrailer\n' "$h" "$n"; done; done > "$PAIRS/in"
for h in "${heads_c[@]}"; do for n in "${nexts_c[@]}"; do printf '%s\n%s\ntrailer\n' "$h" "$n"; done; done >> "$PAIRS/in"
LC_ALL=C sed -E -f "$BEFORE" < "$PAIRS/in" > "$PAIRS/before" 2>"$PAIRS/before.err"
bash -c '. "$1" && ar_redact' _ "$COMMON" < "$PAIRS/in" > "$PAIRS/now" 2>"$PAIRS/now.err"
[ "$(cksum < "$BEFORE" 2>/dev/null)" = "3494262526 3363" ] && check "the old rules are main's file, byte for byte" ok \
  || check "the old rules are main's file, byte for byte" "review-redact-fixtures/before-5148.sed has changed: $(cksum < "$BEFORE" 2>&1)"
lines_in="$(wc -l < "$PAIRS/in" | tr -d ' ')"
[ "$lines_in" = "$(wc -l < "$PAIRS/before" | tr -d ' ')" ] && [ "$lines_in" = "$(wc -l < "$PAIRS/now" | tr -d ' ')" ] \
  && check "every line of the pairs comes back, from the old rules and the new" ok \
  || check "every line of the pairs comes back, from the old rules and the new" "in $lines_in, old $(wc -l < "$PAIRS/before" | tr -d ' '), new $(wc -l < "$PAIRS/now" | tr -d ' '); $(head -c 200 "$PAIRS/before.err" "$PAIRS/now.err")"
# One line of counts: pairs, pairs whose value the old rules hid, pairs hidden before and shown
# now, first lines whose key was hidden before and shows now, and the first three such pairs.
tally="$(awk -v v1="${PV:0:10}" -v v2="${PVR:0:10}" -v k1="${PK:0:10}" -v before="$PAIRS/before" -v now="$PAIRS/now" '
  { getline b < before; getline n < now }
  NR % 3 == 1 { head = $0; if (!index(b, k1) && index(n, k1)) { key++; if (key <= 3) ex = ex " [" $0 " => " n "]" } }
  NR % 3 == 2 { pairs++
    bs = (index(b, v1) || index(b, v2)); ns = (index(n, v1) || index(n, v2))
    if (!bs) hid++
    if (!bs && ns) { less++; if (less <= 3) ex = ex " [" head " // " $0 " => " n "]" } }
  END { printf "%d %d %d %d|%s\n", pairs, hid, less, key, ex }' "$PAIRS/in")"
counts="${tally%%|*}"
set -- $counts
[ "${1:-}" = "520" ] && [ "${2:-}" = "425" ] && check "the pairs are all there: 520, and the old rules hide the value in 425" ok \
  || check "the pairs are all there: 520, and the old rules hide the value in 425" "counted ${1:-none} pairs, ${2:-none} hidden by the old rules"
[ "${3:-}" = "0" ] && check "no value the old rules hid shows on the second line" ok \
  || check "no value the old rules hid shows on the second line" "${3:-none} of ${1:-none} pairs:${tally#*|}"
[ "${4:-}" = "0" ] && check "no key the old rules hid shows on the first line" ok \
  || check "no key the old rules hid shows on the first line" "${4:-none} first lines:${tally#*|}"
rm -rf "$PAIRS"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
