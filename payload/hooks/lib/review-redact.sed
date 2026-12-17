# review-redact.sed: the ONE redactor for text that came from the lessons reviewer (claude-config#581).
# Run with `sed -E -f`, through ar_redact in ai-review-common.sh, never on its own. ar_redact --stderr
# also drops whole settings and permission rule warning lines first; that rule lives there, because
# it must never touch a finding line, which may legitimately name a settings file.
#
# Anything shaped like a credential becomes [REDACTED]: Supabase secret keys, sk- and Stripe style
# keys, JWTs, a Bearer token, an apikey/token/secret/password value, GitHub, Slack, AWS and Google key
# shapes, a secret after a flag and a space (--token VALUE), and a bare Cloudflare API token (#1585).
# Since #1582 it is also the key detector of the local allow rule sweep (lib/local-allow-rules.py),
# which treats any line this changes as holding a key, so a rule added here protects both. A value after a NAME that says what it is keeps the name, so the reader can still tell what
# was withheld. The two generic rules need a long value, so `token: string` in a finding survives.
s/sb_secret_[A-Za-z0-9_-]+/[REDACTED]/g
s/(sk|rk)_(live|test)_[A-Za-z0-9]+/[REDACTED]/g
s/sk-[A-Za-z0-9_-]{8,}/[REDACTED]/g
s/eyJ[A-Za-z0-9_-]{8,}(\.[A-Za-z0-9_-]*)*/[REDACTED]/g
s/([Bb][Ee][Aa][Rr][Ee][Rr])[[:space:]]+[^[:space:]"',]{8,}/\1 [REDACTED]/g
s/([Aa][Pp][Ii][-_]?[Kk][Ee][Yy]|[Tt][Oo][Kk][Ee][Nn]|[Ss][Ee][Cc][Rr][Ee][Tt]|[Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd])(["']?[[:space:]]*[:=][[:space:]]*["']?)[^[:space:]"',]{12,}/\1\2[REDACTED]/g
s/gh[pousr]_[A-Za-z0-9]{16,}/[REDACTED]/g
s/github_pat_[A-Za-z0-9_]{16,}/[REDACTED]/g
s/xox[abprs]-[A-Za-z0-9-]{8,}/[REDACTED]/g
s/AKIA[0-9A-Z]{16}/[REDACTED]/g
s/AIza[0-9A-Za-z_-]{30,}/[REDACTED]/g
# A secret given as a flag's value after a space (#1585): --token VALUE, --api-key VALUE, --auth VALUE.
# The flag keeps its name. A value starting like a path, a variable, a placeholder or the next flag
# is not a secret and is kept, and it needs the same 12 characters as the generic rule above.
s/(--[A-Za-z0-9_-]*([Tt][Oo][Kk][Ee][Nn]|[Aa][Pp][Ii][-_]?[Kk][Ee][Yy]|[Ss][Ee][Cc][Rr][Ee][Tt]|[Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd]|[Aa][Uu][Tt][Hh]))[[:space:]]+["']?[^[:space:]"',()$<./~-][^[:space:]"',()]{11,}/\1 [REDACTED]/g
# A value given to a variable whose upper case name says it holds a secret, any length from six:
# PGPASSWORD=..., DB_PASS=..., AWS_SECRET_ACCESS_KEY=.... A value starting like a variable, a
# command, a path or a placeholder is kept, and so is a short flag like SKIP_KEY_CHECK=1. A quoted
# value is taken whole, every word of it. The word is a whole part of the name: its end (DB_PASS,
# PGPASSWORD, API_KEY), or bounded by _ on both sides or the name's start (SECRET_KEY_BASE), so
# PASSED, AUTHOR, KEYBOARD and NEXTAUTH_URL are not secrets. PASS and AUTH count only as the end,
# since ARCH_PASS_TODAY and AUTH_URL name no secret. A plural (MAX_TOKENS, API_KEYS) is not a
# secret's name. GIT_CONFIG_KEY_n names a git setting, so it is set aside around these rules.
# The rules run only on a line where such a word comes before an =, which a plain search finds at
# a small part of their cost.
/(PASS|SECRET|TOKEN|KEY|AUTH|CREDENTIAL)[A-Z0-9_]*=/{
s/(^|[^A-Za-z0-9_])GIT_CONFIG_KEY_/\1GIT_CONFIG_K@@EY_/g
s/(^|[^A-Za-z0-9_])(([A-Z0-9_]*(PASS|PASSWD|PASSWORD|PASSPHRASE|SECRET|TOKEN|KEY|AUTH|CREDENTIALS?)|([A-Z0-9_]*_)?(PASSWD|PASSWORD|PASSPHRASE|SECRET|TOKEN|KEY|CREDENTIALS?)_[A-Z0-9_]*)=)"[^[$<{/~."][^"]{5,}"/\1\2"[REDACTED]"/g
s/(^|[^A-Za-z0-9_])(([A-Z0-9_]*(PASS|PASSWD|PASSWORD|PASSPHRASE|SECRET|TOKEN|KEY|AUTH|CREDENTIALS?)|([A-Z0-9_]*_)?(PASSWD|PASSWORD|PASSPHRASE|SECRET|TOKEN|KEY|CREDENTIALS?)_[A-Z0-9_]*)=)'[^[$<{/~.'][^']{5,}'/\1\2'[REDACTED]'/g
s/(^|[^A-Za-z0-9_])(([A-Z0-9_]*(PASS|PASSWD|PASSWORD|PASSPHRASE|SECRET|TOKEN|KEY|AUTH|CREDENTIALS?)|([A-Z0-9_]*_)?(PASSWD|PASSWORD|PASSPHRASE|SECRET|TOKEN|KEY|CREDENTIALS?)_[A-Z0-9_]*)=)(["']?)[^[$<{/~.[:space:]"'][^[:space:]"';&|)]{5,}/\1\2\7[REDACTED]/g
s/GIT_CONFIG_K@@EY_/GIT_CONFIG_KEY_/g
}
# A password inside an address (scheme://user:password@host), and after curl's -u or --user in
# the same command, where the user has no % or + (date -u +%H:%M and docker run -u 1000:1000 are
# no user and password).
s/(:\/\/[^/:@[:space:]"']+:)[^/@[:space:]"'$][^/@[:space:]"']*@/\1[REDACTED]@/g
s/(curl[[:space:]]([^|;&]*[[:space:]])?(-u|--user)[[:space:]]*["']?[^[:space:]:"'$%+]+:)[^[:space:]"'$][^[:space:]"']*/\1[REDACTED]/g
# A header whose name is Auth, Authorization, Key, Token, Secret or Signature, alone or as the last
# part after a hyphen, standing at the start of the line or after a space or quote, with a value of
# sixteen characters or more: X-Auth: <hex>, Authorization: <token> with no scheme. A scheme word
# (Basic, Bearer, token) is shorter, so the rules for what follows it still apply. A value that
# starts with - ( or {, or runs on into $ ( { or a dot, is code (forKey:, key: keyOf(x), ${key:-x}).
s/(^|[[:space:]"'])(([A-Za-z0-9]+-)*([Aa][Uu][Tt][Hh]([Oo][Rr][Ii][Zz][Aa][Tt][Ii][Oo][Nn])?|[Kk][Ee][Yy]|[Tt][Oo][Kk][Ee][Nn]|[Ss][Ee][Cc][Rr][Ee][Tt]|[Ss][Ii][Gg][Nn][Aa][Tt][Uu][Rr][Ee]):[[:space:]]*)[^-[:space:]"',$(){}.][^[:space:]"',$(){}.]{15,}([[:space:]"',;]|$)/\1\2[REDACTED]\6/g
# A key in a query string, six characters or more.
s/([?&]([Kk][Ee][Yy]|[Aa][Pp][Ii][-_]?[Kk][Ee][Yy]|[Tt][Oo][Kk][Ee][Nn]|[Aa][Cc][Cc][Ee][Ss][Ss]_[Tt][Oo][Kk][Ee][Nn]|[Ss][Ii][Gg]|[Ss][Ii][Gg][Nn][Aa][Tt][Uu][Rr][Ee]|[Ss][Ee][Cc][Rr][Ee][Tt]|[Pp][Aa][Ss][Ss]([Ww][Oo][Rr][Dd])?|[Aa][Uu][Tt][Hh])=)[^&[:space:]"'#$]{6,}/\1[REDACTED]/g
# A password, secret, token or key as a JSON string of any length holding a digit, so a schema's
# "password": "string" is kept.
s/("([Pp][Aa][Ss][Ss]([Ww][Oo][Rr][Dd]|[Ww][Dd])?|[Ss][Ee][Cc][Rr][Ee][Tt]|[Tt][Oo][Kk][Ee][Nn]|[Aa][Pp][Ii]_?[Kk][Ee][Yy])"[[:space:]]*:[[:space:]]*")[^"]*[0-9][^"]*"/\1[REDACTED]"/g
# A bare Cloudflare API token (#1585): exactly 40 characters of letters, digits, _ and -, standing alone.
# A commit id is 40 characters too, and so is the odd long name, so a run is marked first, and the
# mark is taken off again unless it holds a digit, an upper case letter AND a lower case letter, which
# a random token of that length all but always does and a commit id (lower case hex) never does. A run
# beside a + or a / is a piece of base64 (a package lock's integrity hash) and is not marked: measured
# 2026-10-23 over this repository's 1044 tracked text files, that was the only line the rule changed.
s/(^|[^A-Za-z0-9_+/-])([A-Za-z0-9_-]{40})([^A-Za-z0-9_+/-]|$)/\1@@cf40@@\2@@\3/g
# Twice: a match takes the separator after its run, so a second run one character later has nothing
# before it to match and waits for this pass, which skips the runs already marked (they follow an @).
s/(^|[^A-Za-z0-9_+/@-])([A-Za-z0-9_-]{40})([^A-Za-z0-9_+/-]|$)/\1@@cf40@@\2@@\3/g
s/@@cf40@@([^0-9@]{40})@@/\1/g
s/@@cf40@@([^A-Z@]{40})@@/\1/g
s/@@cf40@@([^a-z@]{40})@@/\1/g
s/@@cf40@@[A-Za-z0-9_-]{40}@@/[REDACTED]/g
# The body of a private key, between its BEGIN and END lines: each line of base64 alone, one for
# one, so a following line that is not base64 is never touched even when the END line is missing.
/-----BEGIN [A-Z ]*PRIVATE KEY-----/,/-----END [A-Z ]*PRIVATE KEY-----/s/^[[:space:]]*[A-Za-z0-9+\/=]{16,}[[:space:]]*$/[REDACTED]/
# A known token cut by a line continuation: each line has been through every rule above, the next
# line is joined to this one only to find the cut, both halves are redacted, and the first line is
# printed and the second sent back through every rule as a line of its own. Lines in, lines out:
# the allow rule sweep pairs each rule with its answer by line. The cut is a known start at the
# start of a word (never the sk- of task- or disk-), or a head a rule above already took out,
# glued to the backslash. The next line's first word is the tail only when no = or : follows it,
# so a name a rule keys on (password=, api_key:) is never taken for one.
/\\$/{
$!N
s/((^|[^A-Za-z0-9-])(sb_secret_|sk-|gh[pousr]_|github_pat_|xox[abprs]-|AKIA|AIza)[A-Za-z0-9_-]*|\[REDACTED\])(\\)(\n)([[:space:]]*)[A-Za-z0-9_-]+([^=:A-Za-z0-9_-]|$)/\2[REDACTED]\4\5\6[REDACTED]\7/
P
D
}
