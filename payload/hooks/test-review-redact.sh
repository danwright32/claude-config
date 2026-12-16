#!/usr/bin/env bash
# Tests for lib/review-redact.sed, the one redactor, run through ar_redact as every caller runs it.
#
# Each shape row plants a made up secret in the place a command or a finding would hold it and
# checks that no part of it comes back. Each keep row checks that text holding no secret comes back
# byte for byte, and with the same number of lines, which the allow rule sweep
# (lib/local-allow-rules.py) relies on to pair each rule with its answer. Every value here is fake.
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

echo "review-redact: shapes a command or a finding can hold a secret in"
gone "a short password in an environment assignment" "PGPASSWORD=hunter2pw psql -c 'select 1'" "hunter2pw"
gone "a long value under a name the list does not hold" "export DB_PASS=Tr0ub4dor-long-value-FAKE0123; echo x" "Tr0ub4dor"
gone "a quoted passphrase of several words, every word" 'PASSPHRASE="correct horse battery staple" gpg --decrypt x' "correct" "horse" "battery" "staple"
gone "a password inside an address" "curl https://deploy:S3cr3tPassw0rdFAKE@example.invalid/x" "S3cr3tPassw0rdFAKE"
gone "a password after curl -u" "curl -u admin:S3cr3tPassw0rdFAKE https://example.invalid/x" "S3cr3tPassw0rdFAKE"
gone "a private key block in a heredoc" "cat > key.pem <<'EOF'
-----BEGIN PRIVATE KEY-----
MIIEvQIBADANBgkqhkiG9w0BAQEFAASCFAKEfakeFAKEfake0123456789abcd
FAKEfakeFAKEfake0123456789abcdFAKEfakeFAKEfake0123456789ab==
-----END PRIVATE KEY-----
EOF" "MIIEvQIBADANBgkqhkiG9w0BAQEFAASC" "FAKEfakeFAKEfake0123456789abcdFAKE"
gone "a 40 character key holding a slash" "AWS_SECRET_ACCESS_KEY=wJalrXUtnFEMI/K7MDENG/bPxRfiCYFAKEKEY012 aws s3 ls" "wJalrXUtnFEMI"
gone "32 hex characters in a header of another name" "curl -H 'X-Auth: 0123456789abcdef0123456789abcdef' https://example.invalid" "0123456789abcdef0123456789abcdef"
gone "a key in a query string" "curl 'https://example.invalid/v1?key=key-FAKE0123fake' > out" "key-FAKE0123fake"
gone "a short password in a JSON body" "curl -d '{\"password\":\"hunter2pw\"}' https://example.invalid" "hunter2pw"
gone "a token in an Authorization header with no scheme" "curl -H 'Authorization: Zz9FAKEfake0123yY8xX7wW6' https://example.invalid" "Zz9FAKEfake0123yY8xX7wW6"
gone "a known token split by a line continuation" "curl -H 'Authorization: token ghp_FAKEfake01\\
23456789abcdFAKE' https://example.invalid" "ghp_FAKEfake01" "23456789abcdFAKE"

echo "review-redact: text with no secret comes back as it went in"
kept "a variable standing for a password" 'PGPASSWORD=$PGPASS psql; export DB_PASS="$(cat ~/.pass)"'
kept "a path after a key name" 'SSH_KEY=~/.ssh/id_ed25519 KEYCHAIN_PATH=/Users/x/Library/Keychains'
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
kept "a private key header with no key under it" '-----BEGIN PRIVATE KEY-----
-----END PRIVATE KEY-----'

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
