#!/usr/bin/env bash
BGF_SETTINGS=(color external textconv big nodiff env-external replace-blob)
BGF_RULES=(committed-binary committed-converter)

bgf__git() {
  local work="$1"
  shift
  git -C "$work" -c user.name=t -c user.email=t@t.t -c commit.gpgsign=false "$@"
}

bgf__write() {
  case "$1" in */*) mkdir -p "${1%/*}" ;; esac
  printf '%s' "$2" > "$1"
}

bgf__attribute() {
  mkdir -p "$1/.git/info"
  printf '%s\n' "$2" >> "$1/.git/info/attributes"
}

bgf_label() {
  case "$1" in
    color) printf '%s' '#3925a color.ui always' ;;
    external) printf '%s' '#3925b diff.external' ;;
    textconv) printf '%s' '#3925c a textconv driver in .git/info/attributes' ;;
    big) printf '%s' '#3925d core.bigFileThreshold 1' ;;
    nodiff) printf '%s' '#3925e -diff in .git/info/attributes' ;;
    env-external) printf '%s' '#3925f GIT_EXTERNAL_DIFF in the environment' ;;
    replace-blob) printf '%s' '#3942b a replace ref on the contents of the file' ;;
    committed-binary) printf '%s' '#3925 a committed rule that marks the file binary' ;;
    committed-converter) printf '%s' '#3925 a committed rule that sends the file through a converter' ;;
    *) printf '%s' "$1" ;;
  esac
}

bgf_repo() {
  local root="$1" path="$2" pushed="$3" unpushed="$4" rule="${5:-}" work="$1/work"
  mkdir -p "$root" || return 1
  {
    printf '#!/bin/sh\nexit 0\n' > "$root/noop.sh"
    chmod +x "$root/noop.sh"
    git init -q --bare "$root/origin.git"
    git init -q -b main "$work"
    bgf__write "$work/README.md" $'baseline\n'
    bgf__write "$work/$path" "$pushed"
    bgf__git "$work" add README.md "$path"
    case "$rule" in
      committed-binary)
        printf '%s binary\n' "$path" > "$work/.gitattributes"
        bgf__git "$work" add .gitattributes ;;
      committed-converter)
        printf '%s diff=converted\n' "$path" > "$work/.gitattributes"
        bgf__git "$work" add .gitattributes
        bgf__git "$work" config diff.converted.textconv "$root/noop.sh" ;;
    esac
    bgf__git "$work" commit -qm init
    bgf__git "$work" remote add origin "$root/origin.git"
    bgf__git "$work" push -qu origin main
    bgf__write "$work/$path" "$unpushed"
    bgf__git "$work" add "$path"
    bgf__git "$work" commit -qm change
  } >/dev/null 2>&1
  printf '%s' "$work"
}

bgf_bend() {
  local work="$1" setting="$2" path="$3" noop="${1%/work}/noop.sh"
  case "$setting" in
    color) bgf__git "$work" config color.ui always ;;
    external) bgf__git "$work" config diff.external "$noop" ;;
    textconv) bgf__git "$work" config diff.hidden.textconv "$noop"; bgf__attribute "$work" "$path diff=hidden" ;;
    big) bgf__git "$work" config core.bigFileThreshold 1 ;;
    nodiff) bgf__attribute "$work" "$path -diff" ;;
    replace-blob) bgf__git "$work" replace "$(bgf__git "$work" rev-parse "HEAD:$path")" "$(bgf__git "$work" rev-parse "@{u}:$path")" ;;
  esac >/dev/null 2>&1
}

bgf_run() {
  local setting="$1" noop="${2%/work}/noop.sh"
  shift 2
  case "$setting" in
    env-external) GIT_EXTERNAL_DIFF="$noop" "$@" ;;
    *) "$@" ;;
  esac
}

bgf_plain_adds() {
  local work="$1" setting="$2" needle="$3" said line
  said="$(bgf_run "$setting" "$work" git -C "$work" diff '@{u}' HEAD 2>/dev/null)"
  while IFS= read -r line; do
    case "$line" in "+"*"$needle"*) return 0 ;; esac
  done <<< "$said"
  return 1
}

bgf_rows() {
  local root="$1" path="$2" pushed="$3" clean="$4" bad="$5" needle="$6" caught="$7" tally="$8"
  local case_named label work rule rc
  work="$(bgf_repo "$root/unbent" "$path" "$pushed" "$bad")"
  if bgf_plain_adds "$work" "" "$needle"; then "$tally" "#3925 control: with nothing bent, plain git shows the line the push adds" ok
  else "$tally" "#3925 control: with nothing bent, plain git shows the line the push adds" "it does not, so the rows after this one prove nothing"; fi
  rc=0; "$caught" "$work" || rc=$?
  if [ "$rc" -eq 0 ]; then "$tally" "#3925 control: with nothing bent, the line is caught" ok
  else "$tally" "#3925 control: with nothing bent, the line is caught" "the gate answered $rc"; fi
  for case_named in "${BGF_SETTINGS[@]}" "${BGF_RULES[@]}"; do
    label="$(bgf_label "$case_named")"
    rule=""
    case " ${BGF_RULES[*]} " in *" $case_named "*) rule="$case_named" ;; esac
    work="$(bgf_repo "$root/$case_named.bad" "$path" "$pushed" "$bad" "$rule")"
    bgf_bend "$work" "$case_named" "$path"
    if bgf_plain_adds "$work" "$case_named" "$needle"; then "$tally" "fixture for $label: plain git in the checkout no longer shows the line" "it still does"
    else "$tally" "fixture for $label: plain git in the checkout no longer shows the line" ok; fi
    rc=0; bgf_run "$case_named" "$work" "$caught" "$work" || rc=$?
    if [ "$rc" -eq 0 ]; then "$tally" "$label: the line the push adds is still caught" ok
    else "$tally" "$label: the line the push adds is still caught" "the gate answered $rc"; fi
    work="$(bgf_repo "$root/$case_named.clean" "$path" "$pushed" "$clean" "$rule")"
    bgf_bend "$work" "$case_named" "$path"
    rc=0; bgf_run "$case_named" "$work" "$caught" "$work" || rc=$?
    if [ "$rc" -eq 1 ]; then "$tally" "control for $label: a push with no such line is let through" ok
    else "$tally" "control for $label: a push with no such line is let through" "the gate answered $rc"; fi
  done
}

bgf_unread_git() {
  local dir="$1" word="$2" real
  real="$(command -v git 2>/dev/null)" || return 1
  mkdir -p "$dir" || return 1
  cat > "$dir/git" <<STUB
#!/usr/bin/env bash
if [ "\${GIT_NO_REPLACE_OBJECTS:-}" = 1 ]; then
  for word in "\$@"; do
    if [ "\$word" = "$word" ]; then
      echo "fatal: this reading was failed by a stand in from lib/bent-git-fixture.sh" >&2
      exit 128
    fi
  done
fi
exec "$real" "\$@"
STUB
  chmod +x "$dir/git"
}

bgf_watching_git() {
  local dir="$1" word="$2" made_in="$3" record="$4" real
  real="$(command -v git 2>/dev/null)" || return 1
  mkdir -p "$dir" || return 1
  cat > "$dir/git" <<STUB
#!/usr/bin/env bash
if [ "\${GIT_NO_REPLACE_OBJECTS:-}" = 1 ]; then
  for word in "\$@"; do
    if [ "\$word" = "$word" ]; then
      count=0
      for left in "$made_in"/push-git.*; do [ -d "\$left" ] && count=\$((count + 1)); done
      printf '%s\n' "\$count" >> "$record"
    fi
  done
fi
exec "$real" "\$@"
STUB
  chmod +x "$dir/git"
}

bgf_left_open() {
  local made_in="$1" left count=0
  for left in "$made_in"/push-git.*; do
    [ -d "$left" ] && count=$((count + 1))
  done
  printf '%s' "$count"
}

bgf__held_row() {
  local root="$1" way="$2" work="$3" bin="$4" run="$5" tally="$6" word="$7" held="$1/made-in.${2// /-}" seen
  mkdir -p "$held"
  : > "$held/seen"
  [ -n "$bin" ] || { bin="$root/watch.${way// /-}"; bgf_watching_git "$bin" "$word" "$held" "$held/seen"; }
  PATH="$bin:$PATH" TMPDIR="$held" BGF_HELD="$held" "$run" "$work"
  if [ "$way" != unread ]; then
    seen="$(sort -u "$held/seen" | tr '\n' ' ')"
    if [ "$seen" = "1 " ]; then "$tally" "#3925 a push that is $way: one reading is open while the gate reads the commits" ok
    else "$tally" "#3925 a push that is $way: one reading is open while the gate reads the commits" "the readings open at each read were [$seen]"; fi
  fi
  if [ "$(bgf_left_open "$held")" = 0 ]; then "$tally" "#3925 a push that is $way: no reading is left open once the gate has ended" ok
  else "$tally" "#3925 a push that is $way: no reading is left open once the gate has ended" "$(bgf_left_open "$held") left in $held"; fi
}

bgf_reading_rows() {
  local root="$1" path="$2" pushed="$3" clean="$4" bad="$5" run="$6" tally="$7" want_rc="$8" word="$9"
  shift 9
  local work needle content
  bgf_unread_git "$root/unread-bin" "$word"
  for content in bad clean; do
    if [ "$content" = bad ]; then work="$(bgf_repo "$root/unread.bad" "$path" "$pushed" "$bad")"
    else work="$(bgf_repo "$root/unread.clean" "$path" "$pushed" "$clean")"; fi
    BGF_RC=""; BGF_SAID=""
    PATH="$root/unread-bin:$PATH" BGF_HELD="" "$run" "$work"
    if [ "$BGF_RC" = "$want_rc" ]; then "$tally" "#3925 a reading of the commits that fails ($word), the push's own line $content: the gate answers $want_rc" ok
    else "$tally" "#3925 a reading of the commits that fails ($word), the push's own line $content: the gate answers $want_rc" "it answered $BGF_RC and said: ${BGF_SAID:0:300}"; fi
    for needle in "$@"; do
      case "$BGF_SAID" in
        *"$needle"*) "$tally" "#3925 a reading of the commits that fails ($word), the push's own line $content: the gate says [$needle]" ok ;;
        *) "$tally" "#3925 a reading of the commits that fails ($word), the push's own line $content: the gate says [$needle]" "it said: ${BGF_SAID:0:300}" ;;
      esac
    done
  done
  bgf__held_row "$root" "caught" "$(bgf_repo "$root/held.bad" "$path" "$pushed" "$bad")" "" "$run" "$tally" "$word"
  bgf__held_row "$root" "let through" "$(bgf_repo "$root/held.clean" "$path" "$pushed" "$clean")" "" "$run" "$tally" "$word"
  bgf__held_row "$root" "unread" "$(bgf_repo "$root/held.unread" "$path" "$pushed" "$bad")" "$root/unread-bin" "$run" "$tally" "$word"
}

bgf_unopened_rows() {
  local root="$1" gate="$2" path="$3" pushed="$4" bad="$5" run="$6" tally="$7" want_rc="$8" nowhere="$1/no-such-folder" work needle
  shift 8
  work="$(bgf_repo "$root/unopened" "$path" "$pushed" "$bad")"
  BGF_RC=""; BGF_SAID=""
  TMPDIR="$nowhere" BGF_HELD="" "$run" "$work"
  if [ "$BGF_RC" = "$want_rc" ]; then "$tally" "#3925 a reading that could not be opened for want of a folder: the gate answers $want_rc" ok
  else "$tally" "#3925 a reading that could not be opened for want of a folder: the gate answers $want_rc" "it answered $BGF_RC and said: ${BGF_SAID:0:300}"; fi
  for needle in "$gate could not open a reading of the commits (no folder could be made in $nowhere), so " "$@"; do
    case "$BGF_SAID" in
      *"$needle"*) "$tally" "#3925 a reading that could not be opened for want of a folder: the gate says [$needle]" ok ;;
      *) "$tally" "#3925 a reading that could not be opened for want of a folder: the gate says [$needle]" "it said: ${BGF_SAID:0:400}" ;;
    esac
  done
  case "$BGF_SAID" in
    *"could not read the repository at"*) "$tally" "#3925 a reading that could not be opened for want of a folder is not blamed on the repository" "it said: ${BGF_SAID:0:400}" ;;
    *) "$tally" "#3925 a reading that could not be opened for want of a folder is not blamed on the repository" ok ;;
  esac
}
