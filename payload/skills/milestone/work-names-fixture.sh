#!/usr/bin/env bash

wnf_setup() {
  WNF_DIR="$1"
  WNF_BIN="$WNF_DIR/bin"
  mkdir -p "$WNF_BIN"
  export WNF_VISIBILITY="$WNF_DIR/visibility"
  export WNF_DECLARED_PUBLIC="$WNF_DIR/declared-public"
  export WNF_LIST="$WNF_DIR/list.json"
  export WNF_READS="$WNF_DIR/reads.log"
  : >"$WNF_VISIBILITY"
  : >"$WNF_DECLARED_PUBLIC"
  : >"$WNF_READS"
  cat >"$WNF_BIN/gh" <<'STUB'
#!/usr/bin/env bash
own="$(cd "$(dirname "$0")" && pwd)"
case "${1:-} ${2:-}" in
  "repo view")
    printf 'repo view %s\n' "${3:-}" >>"$WNF_READS"
    if [ -n "${WNF_VISIBILITY_UNREADABLE:-}" ]; then
      echo "HTTP 503: the stand in for GitHub was told not to answer" >&2
      exit 1
    fi
    vis="$(awk -v want="${3:-}" 'tolower($1) == tolower(want) { print $2; exit }' "$WNF_VISIBILITY")"
    printf '{"nameWithOwner":"%s","visibility":"%s"}\n' "${3:-}" "${vis:-PRIVATE}"
    exit 0 ;;
  "auth status")
    printf '{"hosts":{"github.com":[{"login":"sam","active":true,"state":"success"}]}}\n'
    exit 0 ;;
  "auth token")
    printf 'tok-sam\n'
    exit 0 ;;
  "api graphql")
    case "$*" in
      *expected-visibility*)
        o=""; n=""
        for a in "$@"; do case "$a" in owner=*) o="${a#owner=}" ;; name=*) n="${a#name=}" ;; esac; done
        printf 'declaration %s/%s\n' "$o" "$n" >>"$WNF_READS"
        object=null
        if grep -q -i -x -F "$o/$n" "$WNF_DECLARED_PUBLIC"; then
          object='{"__typename":"Blob","text":"public\n","isBinary":false,"isTruncated":false}'
        fi
        printf '{"data":{"repository":{"nameWithOwner":"%s/%s","object":%s}}}\n' "$o" "$n" "$object"
        exit 0 ;;
    esac ;;
  "api -H")
    case "$*" in
      *contents/repos.json*)
        printf 'work repository list\n' >>"$WNF_READS"
        if [ ! -f "$WNF_LIST" ]; then
          echo "HTTP 404: Not Found" >&2
          exit 1
        fi
        cat "$WNF_LIST"
        exit 0 ;;
    esac ;;
esac
rest=""
old_ifs="$IFS"; IFS=:
for d in $PATH; do
  [ "$d" = "$own" ] && continue
  rest="${rest:+$rest:}$d"
done
IFS="$old_ifs"
PATH="$rest" exec gh "$@"
STUB
  chmod +x "$WNF_BIN/gh"

  printf '%s\n' '{"repos":[{"owner":"Initech-Labs","name":"initech-ledger"},{"owner":"Initech-Labs","name":"quasar"}]}' >"$WNF_DIR/invented-list.json"
  printf '%s\n' 'console.log(JSON.stringify({ state: "missing", file: "the stand in registry", repos: [] }));' >"$WNF_DIR/registry.js"
  printf '%s' '## Projects

On Dans-MacBook-Pro:
- `~/Apps/Quillfeather`: an invented project

## Writing Style
' >"$WNF_DIR/CLAUDE.md"
  export HOOK_TESTS_RUNNING=1
  export WORK_NAMES_EXTRA_HASHES
  WORK_NAMES_EXTRA_HASHES="$(printf '%s' "globex-hq" | python3 -c 'import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())')"
  export WORK_NAMES_PROJECT_LIST="$WNF_DIR/CLAUDE.md"
  export WORK_NAMES_REGISTRY_READER="$WNF_DIR/registry.js"
  export EXPECTED_VISIBILITY_GIT_SECONDS=30
}

wnf_public() {
  printf '%s PUBLIC\n' "$1" >>"$WNF_VISIBILITY"
}

wnf_declares_public() {
  printf '%s\n' "$1" >>"$WNF_DECLARED_PUBLIC"
}

wnf_all_private() {
  : >"$WNF_VISIBILITY"
  : >"$WNF_DECLARED_PUBLIC"
}

wnf_list_readable() {
  cp "$WNF_DIR/invented-list.json" "$WNF_LIST"
}

wnf_list_unreadable() {
  rm -f "$WNF_LIST"
}

wnf_reads() {
  cat "$WNF_READS"
}

wnf_forget_reads() {
  : >"$WNF_READS"
}

wnf_losing_texts() {
  (
    export WNF_TEXT_LOSS="$1" WNF_TEXT_LOST_FROM="$2" WNF_TEXTS_SENT="$WNF_DIR/texts-sent.log"
    shift 2
    : >"$WNF_TEXTS_SENT"
    printf() {
      if [[ "${1:-}" == '%s\0%s\0' ]]; then
        echo text >>"$WNF_TEXTS_SENT"
        if [[ "$(grep -c text "$WNF_TEXTS_SENT")" -ge "$WNF_TEXT_LOST_FROM" ]]; then
          [[ "$WNF_TEXT_LOSS" == silent ]] && return 0
          echo "printf: write error: the stand in for the disk was told it is full" >&2
          return 1
        fi
      fi
      builtin printf "$@"
    }
    export -f printf
    "$@"
  )
}

wnf_texts_sent() {
  grep -c text "$WNF_DIR/texts-sent.log" 2>/dev/null
}
