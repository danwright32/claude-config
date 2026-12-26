#!/usr/bin/env bash
MT_RUNS_NO_WORD="$PS_RUNS_NO_WORD"
MT__HANDED=(); MT__HANDED_NAME=""; MT__HANDED_Q=""

mt__handed_inert() {
  local name="$1" var j end line n=0 value=""
  case "$name" in
    '$'[A-Za-z_]*|'${'[A-Za-z_]*'}')
      var="${name#\$}"; var="${var#\{}"; var="${var%\}}"
      case "$var" in *[!A-Za-z0-9_]*) return 1 ;; esac
      j="${PS__M_FIRST[$PS__HIT]}"; end=$((j + PS__M_COUNT[PS__HIT]))
      while [ "$j" -lt "$end" ]; do
        if [ -z "${PS__R_CMD[$j]}" ]; then
          while IFS= read -r line; do
            case "$line" in
              "$var="*) n=$((n + 1)); value="${line#*=}" ;;
              "$var+="*|"$var["*) return 1 ;;
            esac
          done <<< "${PS__R_ASSIGNS[$j]}"
        else
          case $'\x1f'"${PS__R_WORDS[$j]}"$'\x1f' in
            *$'\x1f'"$var"$'\x1f'*|*$'\x1f'"$var="*|*$'\x1f'"$var+="*|*$'\x1f'"$var["*) return 1 ;;
          esac
          case $'\n'"${PS__R_ASSIGNS[$j]}" in *$'\n'"$var="*|*$'\n'"$var+="*|*$'\n'"$var["*) return 1 ;; esac
        fi
        j=$((j + 1))
      done
      [ "$n" = 1 ] || return 1
      name="$value" ;;
  esac
  case "$name" in /*) name="${name##*/}" ;; esac
  case "$name" in ''|*[[:space:]]*) return 1 ;; esac
  case "$MT_RUNS_NO_WORD" in *" $name "*) ;; *) return 1 ;; esac
  mt__fn_names
  [ "$MT__FN_ALIAS" = 0 ] || return 1
  case "$MT__FN_NAMES" in *" $name "*) return 1 ;; esac
  case "$MT__FN_FILE_DEFS" in *" $name "*) return 1 ;; esac
  return 0
}

MT__FN_FILE_DEFS=" "
mt__fn_file_defs() {
  local f text i end mv mark name special names="" re IFS=$' \t\n'
  local -a listed=()
  read -r -a listed <<< "$MT_RUNS_NO_WORD"
  for name in ${listed[@]+"${listed[@]}"}; do
    for special in '\' '[' ']' '.' '*' '^' '$' '(' ')' '+' '?' '{' '}' '|'; do
      name="${name//"$special"/\\$special}"
    done
    names+="${names:+|}$name"
  done
  re='(^|[^A-Za-z0-9_./-])('"$names"')([[:space:]]+[^[:space:]()]+)*[[:space:]]*\([[:space:]]*\)|(^|[^A-Za-z0-9_])function[[:space:]]'
  local search='
    function hit(s,   b) { if (s ~ re) return 1; b = s; gsub(/[\\"\047]/, "", b); return b ~ re }
    BEGIN { re = ENVIRON["MT_FN_DEF_RE"] }
    hit($0) { found = 1; exit }
    { line = held $0; joined = (held != ""); held = "" }
    sub(/\\$/, "", line) { held = line; next }
    joined && hit(line) { found = 1; exit }
    END { if (!found && held != "" && hit(held)) found = 1; exit found ? 3 : 0 }'
  MT__FN_FILE_DEFS=" "
  for f in "$@"; do
    [ -r "$f" ] || { MT__FN_FILE_DEFS="$MT_RUNS_NO_WORD"; return 0; }
    text="$(LC_ALL=C tr -d '\000' 2>/dev/null < "$f")" || { MT__FN_FILE_DEFS="$MT_RUNS_NO_WORD"; return 0; }
    MT_FN_DEF_RE="$re" LC_ALL=C awk "$search" 2>/dev/null <<< "$text"
    [ "$?" -ne 0 ] || continue
    ps__read "$text"
    if [ "$?" -eq 1 ]; then MT__FN_FILE_DEFS="$MT_RUNS_NO_WORD"; return 0; fi
    i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
    while [ "$i" -lt "$end" ]; do
      mv="${PS__R_MOVE[$i]-}"
      case "$mv" in
        *F:*)
          while [ -n "$mv" ]; do
            mark="${mv%%$'\x1d'*}"
            case "$mark" in F:?*) MT__FN_FILE_DEFS+="${mark#F:} " ;; esac
            case "$mv" in *$'\x1d'*) mv="${mv#*$'\x1d'}" ;; *) mv="" ;; esac
          done ;;
      esac
      i=$((i + 1))
    done
  done
}

MT__FN_NAMES=" "; MT__FN_ALIAS=0; MT__FN_NAMES_OF=""
mt__fn_names() {
  local i end mv mark at="${PS__M_GEN-}:${PS__M_FIRST[$PS__HIT]}:${PS__M_COUNT[$PS__HIT]}"
  case "${PS__M_GEN-}" in ''|*[!0-9]*) at="" ;; esac
  [ -z "$at" ] || [ "$at" != "$MT__FN_NAMES_OF" ] || return 0
  MT__FN_NAMES=" "; MT__FN_ALIAS=0
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    mv="${PS__R_MOVE[$i]-}"
    case "$mv" in
      *F:*)
        while [ -n "$mv" ]; do
          mark="${mv%%$'\x1d'*}"
          case "$mark" in F:?*) MT__FN_NAMES+="${mark#F:} " ;; esac
          case "$mv" in *$'\x1d'*) mv="${mv#*$'\x1d'}" ;; *) mv="" ;; esac
        done ;;
    esac
    case "${PS__R_CMD[$i]}" in alias|alias[[:space:]]*) MT__FN_ALIAS=1 ;; esac
    i=$((i + 1))
  done
  MT__FN_NAMES_OF="$at"
}

mt__handed_in_count() {
  local j first mine="${PS__R_TEXT[$1]}" w=-1 a=0 b=0 x
  mine="${mine#"${mine%%[![:space:]]*}"}"
  [ -n "$mine" ] || return 1
  first="${PS__M_FIRST[$PS__HIT]}"; j=$(($1 - 1))
  while [ "$j" -ge "$first" ]; do
    case "${PS__R_TEXT[$j]}" in *"$mine") ;; *) return 1 ;; esac
    if [ -n "${PS__R_WRAP[$j]}" ]; then w="$j"; break; fi
    j=$((j - 1))
  done
  [ "$w" -ge 0 ] || return 1
  ps__words_at "$w"
  for x in ${PS__W[@]+"${PS__W[@]}"}; do case "$x" in ']'|'))') a=$((a + 1)) ;; esac; done
  ps__words_at "$1"
  for x in ${PS__W[@]+"${PS__W[@]}"}; do case "$x" in ']'|'))') b=$((b + 1)) ;; esac; done
  [ "$a" -gt 0 ] && [ "$a" = "$b" ]
}

mt__handed_runs() {
  local j=$(($1 + 1))
  while [ "$j" -lt "$2" ]; do
    case "${PS__W[$j]}" in
      '<'*|[0-9]'<'*) return 0 ;;
      '>'|'>>'|'>|'|'&>'|'&>>'|[0-9]'>'|[0-9]'>>') j=$((j + 2)) ;;
      '>'*|'&>'*|[0-9]'>'*|-*) j=$((j + 1)) ;;
      *) return 0 ;;
    esac
  done
  return 1
}

mt__handed_quote() {
  local w="$1"
  case "$w" in
    '') MT__HANDED_Q="''" ;;
    *'$'*|*'`'*) w="${w//\\/\\\\}"; w="${w//\"/\\\"}"; MT__HANDED_Q="\"$w\"" ;;
    *"'"*) printf -v MT__HANDED_Q '%q' "$w" ;;
    *[!A-Za-z0-9_./:=@%+,-]*) MT__HANDED_Q="'$w'" ;;
    *) MT__HANDED_Q="$w" ;;
  esac
}

mt__handed_at() {
  local at n k j w base text kind su=0 inside="" file=0
  MT__HANDED=(); MT__HANDED_NAME=""
  case "${PS__R_TOOL[$1]}" in ''|capitals$'\x1d'*) ;; *) return 1 ;; esac
  [ -n "${PS__R_CMD[$1]}" ] || return 1
  case "${PS__R_WRAP[$1]}" in ''|direct$'\x1d'*) ;; *) return 1 ;; esac
  case "${PS__R_WORDS[$1]}" in *$'\x1f'*) ;; *) return 1 ;; esac
  ps__words_at "$1"
  at="${PS__R_AT[$1]:-0}"; n=${#PS__W[@]}
  [ "$((at + 1))" -lt "$n" ] || return 1
  MT__HANDED_NAME="${PS__W[$at]}"
  case "$MT__HANDED_NAME" in for|select|case|'[['|'((') return 1 ;; esac
  case "${PS__R_CMD[$1]}" in '('*) return 1 ;; esac
  ! ps__redirection "$MT__HANDED_NAME" || return 1
  [ -n "${PS__R_WRAP[$1]}" ] || ! mt__handed_inert "$MT__HANDED_NAME" || return 1
  [ "${MT__HANDED_NAME##*/}" != su ] || su=1
  k=$((at + 1))
  while [ "$k" -lt "$n" ]; do
    w="${PS__W[$k]}"; base="${w##*/}"
    if [ -n "$inside" ]; then
      case "$w" in *"$inside"*) inside="" ;; esac
      k=$((k + 1)); continue
    fi
    if [ "$file" = 1 ]; then
      file=0
      case "$w" in
        *'$('*')'*|*'`'*'`'*) ;;
        *'$('*) inside=")" ;;
        *'`'*) inside='`' ;;
      esac
      k=$((k + 1)); continue
    fi
    case "$w" in '<('*|'>('*) ;; *)
      if ps__redirection "$w"; then
        file="$PS__REDIR_FILE"
        case "$w" in *'&') file=1 ;; esac
        k=$((k + 1)); continue
      fi ;;
    esac
    case "$w" in
      *'$('*')'*) ;;
      *'$('*) inside=")"; k=$((k + 1)); continue ;;
      *'`'*'`'*) ;;
      *'`'*) inside='`'; k=$((k + 1)); continue ;;
    esac
    case "$w" in
      *[[:space:]]*)
        [ "$su" = 0 ] || MT__HANDED[${#MT__HANDED[@]}]="line"$'\x1f'"$w"
        k=$((k + 1)); continue ;;
    esac
    kind="$2"
    case "$base" in
      run|run-script)
        case "$2" in
          merge|any) [ "${PS__W[$((k + 1))]-}" != merge ] || MT__HANDED[${#MT__HANDED[@]}]="run"$'\x1f' ;;
        esac
        k=$((k + 1)); continue ;;
      curl|wget|npm) case "$2" in merge|any) ;; *) k=$((k + 1)); continue ;; esac ;;
      *) case " $MT_INTERPRETERS eval source " in
           *" $base "*) mt__handed_runs "$k" "$n" || { k=$((k + 1)); continue; } ;;
           *)
             kind=""
             case "$2" in
               merge) case "$w" in *gh*) kind=tool ;; esac ;;
               push) case "$w" in *git*) kind=tool ;; esac ;;
               any) case "$w" in *gh*|*git*) kind=tool ;; esac ;;
             esac
             [ -n "$kind" ] || { k=$((k + 1)); continue; } ;;
         esac ;;
    esac
    text=""; j="$k"
    while [ "$j" -lt "$n" ]; do
      mt__handed_quote "${PS__W[$j]}"; text+="${text:+ }$MT__HANDED_Q"
      j=$((j + 1))
    done
    MT__HANDED[${#MT__HANDED[@]}]="$kind"$'\x1f'"$text"
    k=$((k + 1))
  done
  [ "${#MT__HANDED[@]}" -gt 0 ] || return 1
  if mt__handed_in_count "$1"; then MT__HANDED=(); return 1; fi
  return 0
}

mt__handed_reads() {
  local text="$1" i end tool
  shift
  ps__read "$text"
  [ "$?" -ne 1 ] || return 0
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    for tool in "$@"; do
      if ps_runs_at "$tool" "$i" "" || [ -n "$PS_RUN_SUB" ]; then return 0; fi
    done
    i=$((i + 1))
  done
  return 1
}

MT__FN_DEFS=" "; MT__FN_HANDS=" "; MT__FN_READ=0
mt__fn_scan() {
  local i first end mv mark near firsts="" hand sub e k n w depth=0 opens edges="" fname text loose=""
  local -a own=() from=() fm=() asks=() askers=()
  mt__fn_names
  MT__FN_DEFS="$MT__FN_NAMES"; MT__FN_HANDS=" "; MT__FN_READ=0
  first="${PS__M_FIRST[$PS__HIT]}"; end=$((first + PS__M_COUNT[PS__HIT])); i="$first"
  while [ "$i" -lt "$end" ]; do
    mv="${PS__R_MOVE[$i]-}"; hand=0; fname=""; opens=0; fm=()
    text="${PS__R_TEXT[$i]}"
    case "${text#"${text%%[![:space:]]*}"}" in
      '}'*) [ "$depth" -eq 0 ] || depth=$((depth - 1)) ;;
    esac
    case "$text" in
      *'{'*)
        [ -z "${PS__R_CMD[$i]}" ] || text="${text%"${PS__R_CMD[$i]}"*}"
        read -r -a from <<< "$text"
        for w in ${from[@]+"${from[@]}"}; do
          case "$w" in *'{') opens=$((opens + 1)) ;; esac
        done ;;
    esac
    case "$mv" in
      *F:*)
        while [ -n "$mv" ]; do
          mark="${mv%%$'\x1d'*}"
          case "$mark" in
            F:?*) fm[${#fm[@]}]="${mark#F:}" ;;
            V:*) hand=1 ;;
          esac
          case "$mv" in *$'\x1d'*) mv="${mv#*$'\x1d'}" ;; *) mv="" ;; esac
        done ;;
      V:*|*$'\x1d'V:*) hand=1 ;;
    esac
    if [ "${#fm[@]}" -gt 0 ]; then
      k=0
      if [ "$i" != "$first" ] || [ "$opens" -gt 0 ]; then fname="${fm[0]}"; k=1; fi
      if [ "$i" = "$first" ]; then
        while [ "$k" -lt "${#fm[@]}" ]; do firsts+="${fm[$k]} "; k=$((k + 1)); done
      fi
    fi
    k=0
    while [ "$k" -lt "$opens" ]; do
      depth=$((depth + 1)); own[$depth]="${fname:-${own[$((depth - 1))]-}}"
      k=$((k + 1))
    done
    if [ -n "$fname" ]; then
      loose=""
      [ "$depth" -gt 0 ] && [ "${own[$depth]-}" = "$fname" ] || loose="$fname"
    fi
    near="$fname"
    [ -n "$near" ] || { [ "$depth" -eq 0 ] || near="${own[$depth]-}"; }
    [ -n "$near" ] || near="$loose"
    case "${PS__R_TOOL[$i]}" in
      git$'\x1d'*)
        sub="${PS__R_TOOL[$i]#git$'\x1d'}"
        case "${sub%%$'\x1d'*}" in *'$'*|*'`'*) hand=1 ;; esac ;;
      ''|capitals$'\x1d'*)
        if [ -z "${PS__R_WRAP[$i]}" ]; then
          case "${PS__R_WORDS[$i]}" in
            *'$@'*|*'$*'*|*'${@'*|*'${*'*|*'$'[0-9]*|*'${'[0-9]*)
              if mt__handed_at "$i" any; then
                for e in "${MT__HANDED[@]}"; do
                  case "$e" in
                    tool$'\x1f'*)
                      if [ -n "$near$firsts" ]; then
                        asks[${#asks[@]}]="${e#*$'\x1f'}"; askers[${#askers[@]}]="${near:+$near }$firsts"
                      fi ;;
                    *) hand=1 ;;
                  esac
                done
              fi
              if [ "$hand" = 0 ] && [ -n "$near$firsts" ]; then
                ps__words_at "$i"
                edges+="$near $firsts"$'\x1f'"${PS__W[${PS__R_AT[$i]:-0}]-}"$'\n'
              fi ;;
          esac
        fi ;;
    esac
    [ "$hand" = 0 ] || MT__FN_HANDS+="${near:+$near }$firsts"
    i=$((i + 1))
  done
  k=0
  while [ "$k" -lt "${#asks[@]}" ]; do
    MT__FN_READ=1
    if mt__handed_reads "${asks[$k]}" gh git; then MT__FN_HANDS+="${askers[$k]}"; fi
    k=$((k + 1))
  done
  k=0
  while [ "$k" -lt 8 ] && [ -n "$edges" ]; do
    n=0
    while IFS= read -r e; do
      [ -n "$e" ] || continue
      case "$MT__FN_HANDS" in *" ${e#*$'\x1f'} "*) ;; *) continue ;; esac
      read -r -a from <<MTFROM
${e%%$'\x1f'*}
MTFROM
      for w in ${from[@]+"${from[@]}"}; do
        case "$MT__FN_HANDS" in *" $w "*) ;; *) MT__FN_HANDS+="$w "; n=1 ;; esac
      done
    done <<MTEOF
$edges
MTEOF
    [ "$n" = 1 ] || break
    k=$((k + 1))
  done
}

mt__push_lettered() {
  local re='p["'"'"'\\]*u["'"'"'\\]*s["'"'"'\\]*h'
  case "$1" in *push*) return 0 ;; esac
  [[ "$1" =~ $re ]]
}

mt__push_handed() {
  local rc i end name pushed=" " sub e k w at n seg defs MT__PUSH_PROTOCOL=""
  local -a calls=() texts=() names=() lines=() subs=() own=() ownat=()
  MT__PUSH_FRONT=""; MT__PUSH_HANDED_OWN=0
  mt__push_lettered "$1" || return 1
  ps__read "$1"; rc=$?
  [ "$rc" -ne 1 ] || return 1
  local cmd="$1"
  set --
  mt__fn_scan
  if [ "$MT__FN_READ" = 1 ]; then ps__read "$cmd"; fi
  cmd=""; defs="$MT__FN_DEFS"
  i="${PS__M_FIRST[$PS__HIT]}"; end=$((i + PS__M_COUNT[PS__HIT]))
  while [ "$i" -lt "$end" ]; do
    case "${PS__R_ASSIGNS[$i]}${PS__R_WORDS[$i]}" in
      *=push*|*'="push'*|*"='push"*)
        mt__flat "${PS__R_ASSIGNS[$i]}" $'\x1f'
        e="$MT__FLAT"$'\x1f'"${PS__R_WORDS[$i]}"$'\x1f'
        while IFS= read -r -d $'\x1f' w; do
          w="${w//[\"\']/}"
          case "$w" in [A-Za-z_]*=push) pushed+="${w%%=*} " ;; esac
        done <<< "$e" ;;
    esac
    case "${PS__R_TOOL[$i]}" in
      git$'\x1d'*)
        sub="${PS__R_TOOL[$i]#git$'\x1d'}"; sub="${sub%%$'\x1d'*}"
        case "$sub" in *'$'*|*'`'*) subs[${#subs[@]}]="$sub" ;; esac ;;
      ''|capitals$'\x1d'*)
        if [ -z "${PS__R_WRAP[$i]}" ]; then
          case $'\x1f'"${PS__R_WORDS[$i]}"$'\x1f' in
            *$'\x1f'push$'\x1f'*) calls[${#calls[@]}]="$i" ;;
          esac
        fi
        case "${PS__R_WORDS[$i]}" in
          *push*)
            if mt__handed_at "$i" push; then
              for seg in "${MT__HANDED[@]}"; do
                texts[${#texts[@]}]="${seg#*$'\x1f'}"; names[${#names[@]}]="$MT__HANDED_NAME"; lines[${#lines[@]}]="${PS__R_TEXT[$i]}"
              done
            fi ;;
        esac ;;
    esac
    i=$((i + 1))
  done
  for i in ${calls[@]+"${calls[@]}"}; do
    ps__words_at "$i"
    at="${PS__R_AT[$i]:-0}"; name="${PS__W[$at]-}"
    [ -n "$name" ] || continue
    case "$MT__FN_HANDS" in *" $name "*) ;; *) continue ;; esac
    k=$((at + 1)); n=0
    while [ "$k" -lt "${#PS__W[@]}" ]; do
      [ "${PS__W[$k]}" != push ] || n=1
      k=$((k + 1))
    done
    [ "$n" = 1 ] || continue
    own[${#own[@]}]="$name"; ownat[${#ownat[@]}]="${PS__R_TEXT[$i]}"
  done
  k=0
  while [ "$k" -lt "${#own[@]}" ]; do
    if ! mt__push_handed_kept "${ownat[$k]}"; then
      MT__PUSH_FRONT="the word push handed to ${own[$k]}, a function that gives its words to git or to a program a variable names"
      return 0
    fi
    k=$((k + 1))
  done
  MT__PUSH_HANDED_OWN=0
  [ "$MT__PUSH_SCRIPT" = 1 ] || [ "$MT__FN_DEFS" != " " ] || subs=()
  for sub in ${subs[@]+"${subs[@]}"}; do
    sub="${sub//[\"\$\{\}]/}"
    case "$pushed" in
      *" $sub "*)
        MT__PUSH_FRONT="a subcommand of git named by the variable $sub, which is set to push apart from the command that runs git"
        return 0 ;;
    esac
  done
  [ "${#texts[@]}" -lt 2 ] || ps__read_each "${texts[@]}"
  k=0
  while [ "$k" -lt "${#texts[@]}" ]; do
    MT__PUSH_HANDED_OWN=0
    case "$defs" in
      *" ${names[$k]} "*)
        if mt__push_handed_kept "${lines[$k]}"; then k=$((k + 1)); continue; fi ;;
    esac
    if ps_is_git_push "${texts[$k]}"; then
      MT__PUSH_FRONT="git's own words handed to ${names[$k]}, a program or function no gate reads"
      return 0
    fi
    k=$((k + 1))
  done
  MT__PUSH_HANDED_OWN=0
  return 1
}
mhb__differs() {
  local said="$2"
  said="${said//$'\n'/ }"
  printf '%s\t%s\n' "$1" "$said" >> "${MERGE_HANDED_DIFFER:-/dev/null}"
}
mhb__asked() {
  [ -z "${MERGE_HANDED_ASKED:-}" ] || printf '%s\n' "$1" >> "$MERGE_HANDED_ASKED"
}
mhb__sync() {
  MT_RUNS_NO_WORD="$PS_RUNS_NO_WORD"; MT__FN_FILE_DEFS="$PS__FN_FILE_DEFS"
}
mhb__keep_new() {
  local text
  text="$(declare -f "$1")" || return 1
  [ -n "$text" ] || return 1
  eval "mhb_new__$text"
}

MHB_MISSING=""
for mhb_fn in ps__handed_at ps__handed_reads ps__fn_file_defs ps__push_lettered ps_handed_push; do
  mhb__keep_new "$mhb_fn" || MHB_MISSING+="${MHB_MISSING:+ }$mhb_fn"
done
unset mhb_fn
[ -z "$MHB_MISSING" ] || return 1

case "${MERGE_HANDED_FAULT:-}" in
  at) mhb_new__ps__handed_at() { PS__HANDED=(); PS__HANDED_NAME=""; return 1; } ;;
  reads) mhb_new__ps__handed_reads() { return 1; } ;;
  defs) mhb_new__ps__fn_file_defs() { PS__FN_FILE_DEFS=" "; } ;;
  lettered) mhb_new__ps__push_lettered() { return 1; } ;;
  whole) mhb_new__ps_handed_push() { PS_HANDED_FRONT=""; PS_HANDED_ASKED=0; return 1; } ;;
esac

ps__handed_at() {
  local rc_new rc_old new old e
  mhb__asked ps__handed_at
  mhb_new__ps__handed_at "$@"; rc_new=$?
  new="$rc_new"$'\x1e'"$PS__HANDED_NAME"
  for e in ${PS__HANDED[@]+"${PS__HANDED[@]}"}; do new+=$'\x1e'"$e"; done
  mhb__sync
  mt__handed_at "$@"; rc_old=$?
  old="$rc_old"$'\x1e'"$MT__HANDED_NAME"
  for e in ${MT__HANDED[@]+"${MT__HANDED[@]}"}; do old+=$'\x1e'"$e"; done
  [ "$new" = "$old" ] || mhb__differs ps__handed_at "the shared reader [$new], the reading before [$old], asked for $2 of [${PS__R_TEXT[$1]:0:400}]"
  return "$rc_new"
}

ps__handed_reads() {
  local rc_new rc_old
  mhb__asked ps__handed_reads
  mhb_new__ps__handed_reads "$@"; rc_new=$?
  mt__handed_reads "$@"; rc_old=$?
  [ "$rc_new" = "$rc_old" ] || mhb__differs ps__handed_reads "the shared reader $rc_new, the reading before $rc_old, asked for [${*:2}] of [${1:0:400}]"
  return "$rc_new"
}

ps__fn_file_defs() {
  local rc_new
  mhb__asked ps__fn_file_defs
  mhb_new__ps__fn_file_defs "$@"; rc_new=$?
  MT_RUNS_NO_WORD="$PS_RUNS_NO_WORD"
  mt__fn_file_defs "$@"
  [ "$PS__FN_FILE_DEFS" = "$MT__FN_FILE_DEFS" ] || mhb__differs ps__fn_file_defs "the shared reader [$PS__FN_FILE_DEFS], the reading before [$MT__FN_FILE_DEFS], asked of [$*]"
  return "$rc_new"
}

ps__push_lettered() {
  local rc_new rc_old
  mhb__asked ps__push_lettered
  mhb_new__ps__push_lettered "$@"; rc_new=$?
  mt__push_lettered "$@"; rc_old=$?
  [ "$rc_new" = "$rc_old" ] || mhb__differs ps__push_lettered "the shared reader $rc_new, the reading before $rc_old, asked of [${1:0:400}]"
  return "$rc_new"
}

ps_handed_push() {
  local rc_new rc_old new old front asked own
  mhb__asked ps_handed_push
  PS__FN_DEFS=" "; PS__FN_HANDS=" "; MT__FN_DEFS=" "; MT__FN_HANDS=" "
  mhb_new__ps_handed_push "$@"; rc_new=$?
  [ "${3:-}" = mt__push_handed_kept ] || return "$rc_new"
  front="$PS_HANDED_FRONT"; asked="$PS_HANDED_ASKED"; own="$MT__PUSH_HANDED_OWN"
  new="$rc_new"$'\x1e'"$PS__FN_DEFS"$'\x1e'"$PS__FN_HANDS"
  if [ "$rc_new" = 0 ]; then
    if [ "$asked" = 1 ]; then new+=$'\x1e'"$front"$'\x1e'"$own"; else new+=$'\x1e'"$front"$'\x1e'0; fi
  fi
  local kept_front="$MT__PUSH_FRONT" MT__PUSH_SCRIPT="${2:-0}"
  mhb__sync
  mt__push_handed "$1"; rc_old=$?
  old="$rc_old"$'\x1e'"$MT__FN_DEFS"$'\x1e'"$MT__FN_HANDS"
  [ "$rc_old" != 0 ] || old+=$'\x1e'"$MT__PUSH_FRONT"$'\x1e'"$MT__PUSH_HANDED_OWN"
  [ "$new" = "$old" ] || mhb__differs ps_handed_push "the shared reader [$new], the reading before [$old], asked of [${1:0:400}]"
  MT__PUSH_FRONT="$kept_front"; MT__PUSH_HANDED_OWN="$own"
  PS_HANDED_FRONT="$front"; PS_HANDED_ASKED="$asked"
  return "$rc_new"
}
