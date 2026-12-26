#!/usr/bin/env bash

_GHA_CKPT_LIB="${BASH_SOURCE[0]%/*}"; [ "$_GHA_CKPT_LIB" != "${BASH_SOURCE[0]}" ] || _GHA_CKPT_LIB=.
# shellcheck source=gh-allowance.sh
. "$_GHA_CKPT_LIB/gh-allowance.sh" || return 1
# shellcheck source=pid-lock.sh
. "$_GHA_CKPT_LIB/pid-lock.sh" 2>/dev/null || true
GHA_CKPT_AGE_DEFAULT=86400

gha__ckpt_lockfile(){ printf '%s/.%s.lock' "${1%/*}" "${1##*/}"; }

gha__ckpt_owner(){ gha__num "${GHA_CKPT_OWNER:-}" "$$"; }

gha__ckpt_ident(){
  local s
  s="$(LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | tr -s ' \t' '  ')"
  s="${s# }"; s="${s% }"
  printf '%s%s' "$1" "${s:+ $s}"
}

gha__ckpt_me(){ gha__ckpt_ident "$(gha__ckpt_owner)"; }

gha__pid_gone(){
  local alive=0
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  pid_running "$1" || alive=$?
  [ "$alive" = 1 ]
}

gha__holder_gone(){
  local pid="${1%% *}" now
  gha__pid_gone "$pid" && return 0
  [ "$pid" != "$1" ] || return 1
  now="$(gha__ckpt_ident "$pid")"
  [ "$now" != "$pid" ] && [ "$now" != "$1" ]
}

gha__ckpt_take(){
  local lock="$1" me="$2" mine="$1.${2%% *}" t holder=""
  GHA_CKPT_HOLDER=""
  ( umask 077 && printf '%s\n' "$me" > "$mine" ) 2>/dev/null || { rm -f "$mine" 2>/dev/null; return 1; }
  gha__wrote
  for t in 1 2; do
    if ln "$mine" "$lock" 2>/dev/null; then gha__wrote; rm -f "$mine"; gha__wrote; return 0; fi
    holder="$(cat "$lock" 2>/dev/null)"
    if [ "$holder" = "$me" ]; then rm -f "$mine"; gha__wrote; return 0; fi
    gha__holder_gone "$holder" || break
    gha__ckpt_break "$lock" "$holder" "$mine"
  done
  rm -f "$mine"; gha__wrote
  holder="${holder%% *}"
  GHA_CKPT_HOLDER="${holder:-unknown}"
  return 2
}

gha__ckpt_break(){
  local brk="$1.break" b
  if ! ln "$3" "$brk" 2>/dev/null; then
    b="$(cat "$brk" 2>/dev/null)"
    [ -n "$b" ] && gha__holder_gone "$b" || return 0
    [ "$(cat "$brk" 2>/dev/null)" != "$b" ] || { rm -f "$brk"; gha__wrote; }
    ln "$3" "$brk" 2>/dev/null || return 0
  fi
  gha__wrote
  if [ "$(cat "$1" 2>/dev/null)" = "$2" ] && gha__holder_gone "$2"; then rm -f "$1"; gha__wrote; fi
  rm -f "$brk"; gha__wrote
}

gha__ckpt_is_hash(){ [[ "$1" =~ ^[0-9a-f]{32}$ ]]; }

gha__ckpt_temp(){ printf '%s/.%s.%s.%s' "${1%/*}" "$2" "${1##*/}" "$$"; }   # DIR new|del

gha__ckpt_drop(){
  local del
  del="$(gha__ckpt_temp "$1" del)"
  rm -rf "$del"; gha__wrote
  mv "$1" "$del" 2>/dev/null || return 1
  gha__wrote
  rm -rf "$del" || return 1
  gha__wrote
}

gha__ckpt_sweep(){
  local d f n found mins me
  mins=$(( ( $(gha__num "${GH_ALLOWANCE_CHECKPOINT_AGE:-}" "$GHA_CKPT_AGE_DEFAULT") + 59 ) / 60 ))
  me="$(gha__ckpt_ident "$$")"
  found="$(find "$1" -mindepth 2 -maxdepth 2 -type d -mmin +"$mins" 2>/dev/null)"
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    gha__ckpt_is_hash "${d##*/}" && [ -f "$d/started" ] && [ ! -L "$d/started" ] || continue
    f="$(gha__ckpt_lockfile "$d")"
    [ "$(cat "$f" 2>/dev/null)" != "$me" ] || continue
    gha__ckpt_take "$f" "$me" || continue
    [ -z "$(find "$d" -maxdepth 0 -mmin +"$mins" 2>/dev/null)" ] || gha__ckpt_drop "$d"
    rm -f "$f"; gha__wrote
  done <<FOUND
$found
FOUND
  found="$(find "$1" -mindepth 2 -maxdepth 2 -type d -name '.*' 2>/dev/null)"
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    [[ "${d##*/}" =~ ^\.(new|del)\.([0-9a-f]{32})\.([0-9]+)$ ]] || continue
    gha__pid_gone "${BASH_REMATCH[3]}" || [ -n "$(find "$d" -maxdepth 0 -mmin +"$mins" 2>/dev/null)" ] || continue
    rm -rf "$d"; gha__wrote
  done <<FOUND
$found
FOUND
  found="$(find "$1" -mindepth 2 -maxdepth 2 -type f -name '.*.lock*' -mmin +"$mins" 2>/dev/null)"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    n="${f##*/}"; n="${n#.}"
    case "$n" in
      *.lock) gha__ckpt_is_hash "${n%.lock}" || continue
              [ ! -d "${f%/*}/${n%.lock}" ] || continue
              [ "$(cat "$f" 2>/dev/null)" != "$me" ] || continue
              gha__ckpt_take "$f" "$me" || continue ;;
      *.lock.break) gha__ckpt_is_hash "${n%.lock.break}" || continue ;;
      *.lock.*) gha__ckpt_is_hash "${n%.lock.*}" && [[ "${n##*.lock.}" =~ ^[0-9]+$ ]] || continue ;;
      *) continue ;;
    esac
    rm -f "$f"; gha__wrote
  done <<FOUND
$found
FOUND
}

gha_checkpoint_release(){
  local f
  [ -n "${GHA_CHECKPOINT:-}" ] || return 0
  f="$(gha__ckpt_lockfile "$GHA_CHECKPOINT")"
  [ "$(cat "$f" 2>/dev/null)" != "$(gha__ckpt_me)" ] || { rm -f "$f"; gha__wrote; }
  return 0
}

gha_checkpoint_open(){
  local base="${GH_ALLOWANCE_CHECKPOINT_DIR:-$HOME/.claude/state/gh-checkpoints}" name dir now started age f lock new rc=0
  GHA_CKPT_RESUMED=""; GHA_CKPT_KEPT=0; GHA_CKPT_HOLDER=""; unset GHA_CHECKPOINT
  name="$(printf '%s' "${1:-reader}" | tr -c 'A-Za-z0-9_-' '_')"
  dir="${base%/}/$name/$(printf '%s' "${2:-}" | gha__hash)"
  now="$(gha__now)"; age="$(gha__num "${GH_ALLOWANCE_CHECKPOINT_AGE:-}" "$GHA_CKPT_AGE_DEFAULT")"
  if ! ( umask 077 && mkdir -p "${base%/}/$name" ); then
    echo "gh-allowance: the checkpoint folder ${base%/}/$name could not be made, so this run keeps no checkpoint and a stopped run would start again from the beginning." >&2
    return 1
  fi
  gha__wrote
  if ! declare -F pid_running >/dev/null; then
    echo "gh-allowance: pid-lock.sh did not load beside gh-allowance-checkpoint.sh, so two runs of one checkpoint could not be kept apart, and this run keeps no checkpoint: a stopped run would start again from the beginning." >&2
    return 1
  fi
  gha__ckpt_sweep "${base%/}"
  lock="$(gha__ckpt_lockfile "$dir")"
  gha__ckpt_take "$lock" "$(gha__ckpt_me)" || rc=$?
  if [ "$rc" = 2 ]; then
    echo "gh-allowance: another run (pid $GHA_CKPT_HOLDER) has the checkpoint $dir open, the same reader with the same arguments, so this run stops before asking GitHub anything: it would ask for and keep the same answers. Run it again once that run has ended; if no such run is going, remove $lock." >&2
    return 2
  fi
  if [ "$rc" != 0 ]; then
    echo "gh-allowance: the checkpoint's lock $lock could not be written, so this run keeps no checkpoint and a stopped run would start again from the beginning." >&2
    return 1
  fi
  if [ -e "$dir" ] && { [ ! -d "$dir" ] || [ ! -f "$dir/started" ] || [ -L "$dir/started" ]; }; then
    echo "gh-allowance: $dir holds no checkpoint's started file, so it was not written by one and is left as it is; this run keeps no checkpoint, and a stopped run would start again from the beginning." >&2
    rm -f "$lock"; gha__wrote
    return 1
  fi
  if [ -d "$dir" ]; then
    started="$(gha__num "$(cat "$dir/started" 2>/dev/null)" 0)"
    if [ "$started" -gt 0 ] && [ $(( now - started )) -le "$age" ] && ( umask 077 && mkdir -p "$dir/kept" ); then
      gha__wrote
      for f in "$dir"/n.*; do [ -e "$f" ] && mv -f "$f" "$dir/kept/" && gha__wrote; done
      for f in "$dir"/a.*; do [ -e "$f" ] && mv -f "$f" "$dir/kept/" && gha__wrote; done
      rm -f "$dir/replays"; gha__wrote
      GHA_CKPT_RESUMED="$started"
      for f in "$dir"/kept/a.*; do [ -e "$f" ] && [ -e "$dir/kept/n.${f##*/a.}" ] && GHA_CKPT_KEPT=$(( GHA_CKPT_KEPT + 1 )); done
    elif ! gha__ckpt_drop "$dir"; then
      echo "gh-allowance: the checkpoint $dir is past resuming and could not be removed, so this run keeps no checkpoint and a stopped run would start again from the beginning." >&2
      rm -f "$lock"; gha__wrote
      return 1
    fi
  fi
  if [ ! -e "$dir" ]; then
    new="$(gha__ckpt_temp "$dir" new)"
    rm -rf "$new"; gha__wrote
    if ! { ( umask 077 && mkdir "$new" ) 2>/dev/null && gha__wrote \
           && ( umask 077 && printf '%s\n' "$now" > "$new/started" ) 2>/dev/null && gha__wrote; } \
      || ! mv "$new" "$dir" 2>/dev/null || ! gha__wrote || [ -e "$dir/${new##*/}" ] || [ -e "$new" ]; then
      [ ! -d "$dir/${new##*/}" ] || mv "$dir/${new##*/}" "$new" 2>/dev/null
      rm -rf "$new"
      echo "gh-allowance: the checkpoint $dir could not be made, so this run keeps no checkpoint and a stopped run would start again from the beginning." >&2
      rm -f "$lock"; gha__wrote
      return 1
    fi
  fi
  GHA_CHECKPOINT="$dir"; export GHA_CHECKPOINT
}

gha_checkpoint_value(){
  local f
  gha__ckpt_ok || { printf '%s' "${2:-}"; return 0; }
  f="$GHA_CHECKPOINT/v.$(printf '%s' "$1" | tr -c 'A-Za-z0-9_-' '_')"
  if [ -f "$f" ]; then cat "$f"; return 0; fi
  { ( umask 077 && printf '%s' "${2:-}" > "$f.${GHA__SELF:-$$}" ) 2>/dev/null && gha__wrote && mv "$f.${GHA__SELF:-$$}" "$f" 2>/dev/null && gha__wrote; } \
    || echo "gh-allowance: the value $1 could not be kept in the checkpoint at $GHA_CHECKPOINT, so a resumed run would not share it." >&2
  printf '%s' "${2:-}"
}

gha_checkpoint_close(){
  if gha__ckpt_ok && ! gha__ckpt_drop "$GHA_CHECKPOINT"; then
    echo "gh-allowance: the checkpoint $GHA_CHECKPOINT could not be removed; it holds GitHub's answers until the next open of any checkpoint sweeps it, once the folder has gone unchanged longer than GH_ALLOWANCE_CHECKPOINT_AGE seconds ($(gha__num "${GH_ALLOWANCE_CHECKPOINT_AGE:-}" "$GHA_CKPT_AGE_DEFAULT") now)." >&2
  fi
  gha_checkpoint_release
  unset GHA_CHECKPOINT
  return 0
}

gha_checkpoint_command(){
  case "${1:-}" in
    checkpoint-open) gha_checkpoint_open "${2:-}" "${3:-}" || return $?; printf '%s\t%s\t%s\n' "$GHA_CHECKPOINT" "$GHA_CKPT_RESUMED" "$GHA_CKPT_KEPT" ;;
    checkpoint-value) gha_checkpoint_value "${2:-}" "${3:-}"; echo ;;
    checkpoint-close) gha_checkpoint_close ;;
    *) gha__command "$@" ;;
  esac
}
