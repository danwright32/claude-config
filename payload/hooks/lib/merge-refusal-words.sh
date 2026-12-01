#!/usr/bin/env bash
# What a push gate's refusal says after its first line, where this checkout does not merge, or
# does not read the history, as the repository's objects alone do: what was found here that can
# do that, and how to take it away for one push.
#
# Sourced, never executed, after lib/push-scope.sh, by every gate that refuses through
# ps_set_apart and by lib/push-changes.sh. Nothing here decides a push: lib/push-scope.sh prints a refusal's first
# line before it asks this file for anything, so a missing copy changes the words and never the
# answer. It is a file of its own so that the merge helper, which sources lib/push-scope.sh and
# never refuses a push, does not carry these words.
#
# Callers can rely on: ps__merged_refusal_rest and ps__history_refusal_rest print whole lines on
# standard output and return 0; neither writes a file, changes a setting or runs a program the
# checkout holds.

# A file inside the git folder, where git keeps it for this checkout: in a linked worktree that is
# the main checkout's git folder, not the worktree's.
ps__git_file() {   # $1 = the path inside the git folder, as git names it
  local p
  p="$(git rev-parse --path-format=absolute --git-path "$1" 2>/dev/null)" || return 1
  case "$p" in /*) printf '%s' "$p" ;; *) return 1 ;; esac
}

# A path as the person can use it: from the top of the working tree where it lies inside, as
# .git/info/grafts does in an ordinary checkout, and whole where it lies elsewhere.
ps__shown() {   # $1 = an absolute path
  local top
  top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""
  case "$1" in
    "$top"/*) if [ -n "$top" ]; then printf '%s' "${1#"$top"/}"; return 0; fi ;;
  esac
  printf '%s' "$1"
}

# The attributes file git reads for every repository of this user, and the one for every
# repository on this machine: git says where each is, and before git could say (git var knows
# them from 2.41), the first is the file core.attributesFile names or its documented default.
ps__attr_global() {
  local p
  p="$(git var GIT_ATTR_GLOBAL 2>/dev/null)" && [ -n "$p" ] && { printf '%s' "$p"; return 0; }
  p="$(git config --type=path --get core.attributesfile 2>/dev/null)" && [ -n "$p" ] && { printf '%s' "$p"; return 0; }
  if [ -n "${XDG_CONFIG_HOME:-}" ]; then printf '%s' "$XDG_CONFIG_HOME/git/attributes"
  elif [ -n "${HOME:-}" ]; then printf '%s' "$HOME/.config/git/attributes"
  else return 1; fi
}
ps__attr_system() {
  local p
  p="$(git var GIT_ATTR_SYSTEM 2>/dev/null)" && [ -n "$p" ] && printf '%s' "$p"
}

# Every place git reads attributes from, as one sentence for a refusal.
ps__attr_places() {
  local info glob sys out
  info="$(ps__git_file info/attributes)" && info="$(ps__shown "$info")" || info="info/attributes in the git folder"
  out="Git reads attributes from a .gitattributes file in the file's folder or any folder above it, from $info"
  glob="$(ps__attr_global)" && out="$out, from $glob (for every repository of this user: the file core.attributesFile names, or git's default)"
  sys="$(ps__attr_system)" && out="$out, from $sys (for every repository on this machine)"
  printf '%s, and, in place of the working tree'"'"'s files, from the tree attr.tree or GIT_ATTR_SOURCE names.' "$out"
}

# Where the things that change history are kept, as one sentence for a refusal.
ps__history_places() {
  local grafts shallow
  grafts="$(ps__git_file info/grafts)" && grafts="$(ps__shown "$grafts")" || grafts="info/grafts in the git folder"
  shallow="$(ps__git_file shallow)" && shallow="$(ps__shown "$shallow")" || shallow="shallow in the git folder"
  printf 'git replace -l lists replace refs; a grafts file is %s, or the file GIT_GRAFT_FILE names; a shallow file is %s.' "$grafts" "$shallow"
}

# What this checkout holds that can change what git says of history, for a refusal to name. With
# "found", one line, the kinds parted by "; ", or nothing; with "remedy", what takes each away for
# one push, as sentences. It names what is there, not which one made the difference.
ps__local_history_settings() {   # $1 = found | remedy
  local found="" todo="" p
  if [ -n "$(git replace -l 2>/dev/null)" ]; then
    found="a replace ref (git replace -l)"
    todo="git replace -l --format=medium lists each replace ref with what stands in for it; git replace -d <object> takes one away, and git replace <object> <replacement> puts it back."
  fi
  if [ -n "${GIT_GRAFT_FILE:-}" ] && [ -s "$GIT_GRAFT_FILE" ]; then
    found="${found:+$found; }a graft (the file GIT_GRAFT_FILE names)"
    todo="${todo:+$todo }Move the grafts file GIT_GRAFT_FILE names, $GIT_GRAFT_FILE, to another name, and back afterwards."
  elif p="$(ps__git_file info/grafts)" && [ -s "$p" ]; then
    p="$(ps__shown "$p")"
    found="${found:+$found; }a graft ($p)"
    todo="${todo:+$todo }Move the grafts file $p to another name, and back afterwards."
  fi
  if p="$(ps__git_file shallow)" && [ -s "$p" ]; then
    found="${found:+$found; }a shallow file ($(ps__shown "$p"))"
    todo="${todo:+$todo }git fetch --unshallow origin brings in the history the shallow file cuts off, and leaves nothing to put back."
  fi
  if [ "$1" = remedy ]; then printf '%s' "$todo"; else printf '%s' "$found"; fi
}

# The folders whose .gitattributes file can reach the listed files: each folder above one of them,
# below the top of the working tree, once.
ps__attr_folders() {   # $1 = files, one a line, as paths from the top of the working tree
  local n d seen=$'\n'
  while IFS= read -r n; do
    d="$n"
    while case "$d" in */*) true ;; *) false ;; esac; do
      d="${d%/*}"
      case "$seen" in *$'\n'"$d"$'\n'*) break ;; esac
      seen="$seen$d"$'\n'
      printf '%s\n' "$d"
    done
  done <<< "${1:-}"
}

# What this checkout holds that can change a merge, for the refusal to name: one line, the kinds
# parted by "; ", or nothing. Read with git config, git var, a listing of refs and tests of files,
# none of which reads or writes an index, so no program the checkout holds runs for it. It names
# what is there, not which one made the difference: that the person finds with the commands the
# refusal gives. An attributes file is looked for in every place git reads one from; among the
# working tree's .gitattributes files, in the folders above the files the two merges give
# differently, which are the ones that can reach those files.
ps__local_merge_settings() {   # $1 = the files the two merges give differently, one a line, or nothing
  local found="" keys k top p d
  keys="$(git config --name-only --get-regexp '^merge\..+\.driver$' 2>/dev/null)" || keys=""
  while IFS= read -r k; do [ -n "$k" ] && found="${found:+$found; }a merge driver ($k)"; done <<< "$keys"
  keys="$(git config --name-only --get-regexp '^filter\..+\.(clean|smudge|process)$' 2>/dev/null)" || keys=""
  while IFS= read -r k; do [ -n "$k" ] && found="${found:+$found; }a filter ($k)"; done <<< "$keys"
  keys="$(git config --name-only --get-regexp '^(merge\.(conflictstyle|renames|renamelimit|directoryrenames|renormalize|default)|diff\.(renames|renamelimit|algorithm))$' 2>/dev/null)" || keys=""
  while IFS= read -r k; do [ -n "$k" ] && found="${found:+$found; }a merge setting ($k)"; done <<< "$keys"
  top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""
  if [ -n "$top" ]; then
    [ -s "$top/.gitattributes" ] && found="${found:+$found; }an attributes file (.gitattributes)"
    while IFS= read -r d; do
      [ -n "$d" ] && [ -s "$top/$d/.gitattributes" ] && found="${found:+$found; }an attributes file ($d/.gitattributes)"
    done <<< "$(ps__attr_folders "${1:-}")"
  fi
  p="$(ps__git_file info/attributes)" && [ -s "$p" ] && found="${found:+$found; }an attributes file ($(ps__shown "$p"))"
  k="$(git config --get core.attributesfile 2>/dev/null)" || k=""
  if [ -n "$k" ]; then found="${found:+$found; }an attributes file (core.attributesFile names $k)"
  elif p="$(ps__attr_global)" && [ -s "$p" ]; then found="${found:+$found; }an attributes file ($p, read for every repository of this user)"; fi
  p="$(ps__attr_system)" && [ -s "$p" ] && found="${found:+$found; }an attributes file ($p, read for every repository on this machine)"
  k="$(git config --get attr.tree 2>/dev/null)" || k=""
  [ -n "$k" ] && found="${found:+$found; }attributes read from a tree (attr.tree names $k)"
  [ -n "${GIT_ATTR_SOURCE:-}" ] && found="${found:+$found; }attributes read from a tree (GIT_ATTR_SOURCE names $GIT_ATTR_SOURCE)"
  k="$(ps__local_history_settings found)"
  [ -n "$k" ] && found="${found:+$found; }$k"
  printf '%s' "$found"
}

# ---- the exact commands that unset a merge driver or a filter for one push (claude-config#3908) ----
# A driver or a filter is taken away by renaming its section, in the one file that holds it, to a
# name git gives no meaning, and put back by renaming it back. Unsetting its keys does not serve:
# a key left behind (a driver's name with no command) makes git's merge die, and once every key is
# unset git drops the section and writes it again at the end of the file. The rename moves every
# key at once and prints no value, so a command line that holds a credential is never shown.
#
# A command is printed only where it works as printed and leaves the file byte for byte as it was
# once undone: every key of the section is in one file, that file is found and can be written,
# every line there that opens the section, or that git's rename would take for its header, is the
# line git itself writes, alone on its line, the file holds no section set aside before and no
# null byte, and the name and the path paste on one line. Anywhere else the refusal says why there is none and names
# the key and the place, as git gives it.
#
# Git's rename finds a header by its own reading of a line, which is not the reading git's
# settings parser makes: it misses a section word written with a capital and a header that follows
# another on one line, and it takes a header written with other spacing, a dot, or an escape git
# would not write, and writes it again in git's own spelling. It also takes any line that begins
# as the header does as far as a ], such as the header of a section whose name goes on after one,
# and writes the rest of that line where git cannot read it. So the header is tested twice, once
# by each reading.
PS_SET_ASIDE="off-for-one-push"

# Text in single quotes for a shell, whatever it holds.
ps__sq() {   # $1 = the text
  local q="'" r="'\\''"
  printf "'%s'" "${1//$q/$r}"
}

# The keys of one section, in the order git lists them, from a listing of key names.
ps__section_keys() {   # $1 = the section, as merge.<name>  stdin = key names, one a line
  local k
  while IFS= read -r k; do [ "${k%.*}" = "$1" ] && printf '%s\n' "$k"; done
  return 0
}

# Whether git's rename would take a line for the header of a section, read a character at a time
# as git's rename reads one: the section's word, then a dot and the name, or spaces and the name
# in double quotes, where a backslash before a character stands for that character. Git stops
# reading at the line's first ], inside the quotes too, and asks only whether the name it looks
# for has ended there, so a longer name that holds a ] is taken for the shorter one. Where git
# would read past the end of the name it looks for, the line counts as taken. PS_RENAME_WHOLE is
# 1 where the name on the line was read to its own end, and 0 where a ] cut it short.
ps__rename_reads() {   # $1 = a line of a settings file  $2 = the section's word  $3 = its name
  local buf="$1" want="$2.$3" i j dot=0 c
  PS_RENAME_WHOLE=0
  buf="${buf#"${buf%%[![:space:]]*}"}"
  case "$buf" in "[$2"*) ;; *) return 1 ;; esac
  j="${#2}"; i=$((j+1))
  while c="${buf:i:1}"; [ -n "$c" ] && [ "$c" != "]" ]; do
    if [ "$dot" = 0 ]; then
      case "$c" in
        [[:space:]])
          dot=1
          [ "${want:j:1}" = "." ] || return 1
          j=$((j+1)); i=$((i+1))
          while case "${buf:i:1}" in [[:space:]]) true ;; *) false ;; esac; do i=$((i+1)); done
          [ "${buf:i:1}" = '"' ] || break
          i=$((i+1)); continue ;;
      esac
    else
      case "$c" in
        \\)
          i=$((i+1)); c="${buf:i:1}"
          if [ -z "$c" ]; then [ -z "${want:j:1}" ]; return; fi ;;
        \")
          i=$((i+1))
          while case "${buf:i:1}" in [[:space:]]) true ;; *) false ;; esac; do i=$((i+1)); done
          PS_RENAME_WHOLE=1
          break ;;
      esac
    fi
    if [ "$c" != "${want:j:1}" ]; then j=$((j+1)); break; fi
    j=$((j+1)); i=$((i+1))
  done
  [ "$dot" = 0 ] && PS_RENAME_WHOLE=1
  [ "${buf:i:1}" = "]" ] && [ -z "${want:j:1}" ]
}

# Whether a file holds a null byte. Git's rename cuts a line short at one and joins the next line
# to it, and a line read in the shell has lost the byte, so no reading of a line here sees one.
ps__holds_null() {   # $1 = the file
  [ -n "$({ LC_ALL=C tr -d -c '\000' < "$1" | LC_ALL=C tr '\000' 'x'; } 2>/dev/null)" ]
}

# How one settings file opens a section, for the commands to be given or not: "plain" where every
# line git's rename would take for its header is the line git writes, "odd" where one is not, or
# has no line end, or the file holds a null byte, "aside" where a line opens the section's set
# aside name. The file's
# text is read, never changed: git is given it on standard input as the first command would leave
# it, and must then list no key of the section.
ps__header_state() {   # $1 = the file  $2 = merge | filter  $3 = the name  $4 = the section, as merge.<name>
  local f="$1" kind="$2" name="$3" sec="$4" esc line head offhead text="" odd=0 aside=0 left ended=1
  esc="${name//\\/\\\\}"; esc="${esc//\"/\\\"}"
  head="[$kind \"$esc\"]"; offhead="[$kind-$PS_SET_ASIDE \"$esc\"]"
  [ -r "$f" ] || { printf 'odd'; return 0; }
  if ps__holds_null "$f"; then printf 'odd'; return 0; fi
  while IFS= read -r line || { [ -n "$line" ] && ended=0; }; do
    if [ "$line" = "$head" ]; then
      # Git's rename writes the header again with a line end, which the file's last line may lack.
      [ "$ended" = 0 ] && odd=1
      text="$text$offhead"$'\n'; continue
    fi
    text="$text$line"$'\n'
    case "$line" in
      *"["*)
        ps__rename_reads "$line" "$kind" "$name" && odd=1
        # A line the second command would take that does not name the set aside section whole
        # is another section's, which that command would break.
        if ps__rename_reads "$line" "$kind-$PS_SET_ASIDE" "$name"; then
          if [ "$PS_RENAME_WHOLE" = 1 ]; then aside=1; else odd=1; fi
        fi ;;
    esac
  done < "$f"
  if [ "$aside" = 1 ]; then printf 'aside'; return 0; fi
  left="$(printf '%s' "$text" | git config --file - --name-only --list 2>/dev/null)" || odd=1
  [ -n "$(printf '%s\n' "$left" | ps__section_keys "$sec")" ] && odd=1
  if [ "$odd" = 1 ]; then printf 'odd'; else printf 'plain'; fi
}

# The file git writes when it is told to change a settings file: a link is followed to the file it
# stands for, as far as git follows one, because git makes its lock file beside that file.
ps__written_file() {   # $1 = a settings file's path : the path git writes, or nothing where it cannot be told
  local t="$1" l hops=0
  while [ -L "$t" ]; do
    [ "$hops" -lt 5 ] || return 1
    l="$(readlink "$t" 2>/dev/null)" && [ -n "$l" ] || return 1
    case "$l" in /*) t="$l" ;; *) t="${t%/*}/$l" ;; esac
    hops=$((hops+1))
  done
  [ -f "$t" ] && printf '%s' "$t"
}

# Whether other repositories read a settings file too: the user's own and the machine's, and any
# file that lies under neither this repository's git folder nor its working tree.
ps__read_elsewhere() {   # $1 = the scope git gives the file's settings  $2 = the file
  local top common
  case "$1" in global|system) return 0 ;; esac
  top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""
  common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || common=""
  case "$2" in "$top"/*) [ -n "$top" ] && return 1 ;; esac
  case "$2" in "$common"/*) [ -n "$common" ] && return 1 ;; esac
  return 0
}

ps__unset_words() {   # $1 = merge | filter  $2 = the driver's or the filter's name  $3 = what the refusal calls it
  local kind="$1" name="$2" what="$3" sec="$1.$2" off="$1-$PS_SET_ASIDE.$2" re="^$1\\..+\\..+\$"
  local scope origin kv key places="" n=0 here="" f="" none all state target where="" wide=":"
  none="No exact command can be given to unset the $what $name for one push:"
  case "$name" in
    *[[:cntrl:]]*) printf '%s\n' "No exact command can be given to unset a $what for one push: its name holds a character that does not paste on one line."; return 0 ;;
  esac
  if ! git config -z --show-scope --show-origin --get-regexp "$re" >/dev/null 2>&1; then
    printf '%s\n' "$none git here could not say which file $sec.* is set in (git config --show-scope needs git 2.26 or later)."
    return 0
  fi
  # git parts its fields with a null byte, which a shell variable cannot hold, so the listing is
  # read with each one turned into the file separator character. A setting that already holds
  # that character would part a field in two, so no command is given then.
  if [ -n "$(git config -z --show-scope --show-origin --get-regexp "$re" 2>/dev/null | LC_ALL=C tr -d -c '\034')" ]; then
    printf '%s\n' "$none the settings beside $sec.* could not be read apart for certain, because one of them holds a control character (the file separator, byte 28)."
    return 0
  fi
  all="$(git config -z --show-scope --show-origin --get-regexp "$re" 2>/dev/null | LC_ALL=C tr '\0' '\034')"
  while IFS= read -r -d $'\034' scope && IFS= read -r -d $'\034' origin && IFS= read -r -d $'\034' kv; do
    key="${kv%%$'\n'*}"
    [ "${key%.*}" = "$sec" ] || continue
    here="$here$key"$'\n'
    case $'\n'"$places" in
      *$'\n'"$origin"$'\n'*) ;;
      *) places="$places$origin"$'\n'; n=$((n+1)); where="$scope" ;;
    esac
  done <<< "$all"
  origin="${places%$'\n'}"
  if [ "$n" -ne 1 ]; then
    origin="${origin//$'\n'/; }"
    printf '%s\n' "$none its keys ($sec.*) are set in $n places, and each has to be taken out for the push and put back afterwards. The places, as git names them: ${origin//[[:cntrl:]]/?}."
    return 0
  fi
  case "$origin" in
    file:/*) f="${origin#file:}" ;;
    file:*) f="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$f" ] && f="$f/${origin#file:}" || f="" ;;
    "command line:"*)
      printf '%s\n' "$none $sec.* is set on git's command line or in the variables the push gates run with (GIT_CONFIG_COUNT with GIT_CONFIG_KEY_<n> and GIT_CONFIG_VALUE_<n>, or GIT_CONFIG_PARAMETERS), where no git config command reaches it. Take it out of those variables for this push, and put it back afterwards."
      return 0 ;;
  esac
  case "$f" in
    *[[:cntrl:]]*)
      printf '%s\n' "$none $sec.* is set in ${f//[[:cntrl:]]/?}, a path that holds a character that does not paste on one line (shown here as a question mark)."
      return 0 ;;
  esac
  if [ -z "$f" ] || [ ! -f "$f" ]; then
    printf '%s\n' "$none git says $sec.* is set in $origin, and no file was found there that a git config command can change."
    return 0
  fi
  if [ "$(git config --file "$f" --name-only --get-regexp "$re" 2>/dev/null | ps__section_keys "$sec")" != "${here%$'\n'}" ]; then
    printf '%s\n' "$none the keys git reads for $sec.* from $f are not the keys that file lists when it is read alone, as happens when a file is included more than once, so no command could be checked against the file."
    return 0
  fi
  case "$name" in
    *"]"*)
      printf '%s\n' "$none $sec.* is set in $f, and git's rename command reads a section's name only as far as the first ], which this name holds, so it would not find the section."
      return 0 ;;
  esac
  state="$(ps__header_state "$f" "$kind" "$name" "$sec")"
  if [ "$state" = aside ] || [ -n "$(git config --file "$f" --name-only --get-regexp "^$kind-$PS_SET_ASIDE\\..+\\..+\$" 2>/dev/null | ps__section_keys "$off")" ]; then
    printf '%s\n' "$none $sec.* is set in $f, which already holds a section $off, a $what set aside before and not put back, and the commands would mix the two. Compare the keys of the two sections in that file, $sec and $off: git reads only $sec. Edit the file so that the keys you use are under $sec and the section $off is gone, then push again to read the commands."
    return 0
  fi
  if [ "$state" != plain ] && ps__holds_null "$f"; then
    printf '%s\n' "$none $sec.* is set in $f, and that file holds a null byte, at which git's rename command cuts a line short and joins the next line to it, so the commands would not leave the file as it was."
    return 0
  fi
  if [ "$state" != plain ]; then
    printf '%s\n' "$none $sec.* is set in $f, where a line that opens the section, or one git's rename command would take for its header, is not written exactly as git writes it (git writes [$kind \"<name>\"], alone on its line), and git's rename command would miss such a line, or would not leave the file as it was once undone."
    return 0
  fi
  target="$(ps__written_file "$f")" || target=""
  if [ -z "$target" ]; then
    printf '%s\n' "$none $sec.* is set in $f, a link that could not be followed to the file it stands for."
    return 0
  fi
  if [ ! -w "${target%/*}" ]; then
    printf '%s\n' "$none $sec.* is set in $f, and the folder git would write that file in, ${target%/*}, cannot be written from here."
    return 0
  fi
  if [ ! -w "$target" ]; then
    printf '%s\n' "$none $sec.* is set in $f, and that file is read only. Git would replace it all the same, and no command is given for a file marked as not to be changed."
    return 0
  fi
  ps__read_elsewhere "$where" "$f" && wide=". Until the second command is run, the $what $name is off in every repository that reads that file, not only this one:"
  printf '%s\n' "To unset the $what $name for one push, run this. It moves the keys $sec.* to a section name git gives no meaning, in the file that holds them, and deletes nothing$wide"
  printf '  git config --file %s --rename-section %s %s\n' "$(ps__sq "$f")" "$(ps__sq "$sec")" "$(ps__sq "$off")"
  printf '%s\n' "Then push again. Afterwards put it back, exactly as it was, with:"
  printf '  git config --file %s --rename-section %s %s\n' "$(ps__sq "$f")" "$(ps__sq "$off")" "$(ps__sq "$sec")"
}

# The sections the listed files use, one a line: merge.<name> for the value of a file's merge
# attribute, for merge.default where a file has none, and for the driver a named one hands the
# merge of two merge bases to, and filter.<name> for the value of a file's filter attribute. Fails
# where that cannot be told, and the caller then leaves nothing out.
#
# git check-attr reads the index, and reading it runs the program core.fsmonitor names, so it is
# asked with that setting off. In a partial clone it fetches a .gitattributes file the clone
# lacks, which runs whatever the remote's settings name, so there it is not asked at all. A path
# git printed in quotes is not the path's own text, so a list that holds one is not asked either.
ps__attr_named() {   # $1 = the files, one a line, as paths from the top of the working tree
  local top out path attr val got=0 want=0 named=$'\n' dflt=0 s r
  [ -n "${1:-}" ] || return 1
  case $'\n'"$1" in *$'\n"'*|*$'\034'*) return 1 ;; esac
  [ -z "$(git config --name-only --get-regexp '^(extensions\.partialclone|remote\..+\.(promisor|partialclonefilter))$' 2>/dev/null)" ] || return 1
  top="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$top" ] || return 1
  while IFS= read -r path; do want=$((want+2)); done <<< "$1"
  out="$(printf '%s\n' "$1" | LC_ALL=C tr '\n' '\0' | git --no-pager -C "$top" -c core.fsmonitor=false check-attr -z --stdin merge filter 2>/dev/null | LC_ALL=C tr '\0' '\034')"
  # Two answers a file, each a path, an attribute and a value: any other shape is a git that
  # failed part way or a value that holds the character the answers are read apart at.
  while IFS= read -r -d $'\034' path && IFS= read -r -d $'\034' attr && IFS= read -r -d $'\034' val; do
    got=$((got+1))
    case "$attr" in
      merge) [ "$val" = unspecified ] && dflt=1 ;;
      filter) ;;
      *) return 1 ;;
    esac
    case "$named" in *$'\n'"$attr.$val"$'\n'*) ;; *) named="$named$attr.$val"$'\n' ;; esac
  done <<< "$out"
  [ "$got" -eq "$want" ] || return 1
  if [ "$dflt" = 1 ]; then
    val="$(git config --get merge.default 2>/dev/null)" || val=""
    [ -n "$val" ] && named="${named}merge.$val"$'\n'
  fi
  out="$named"
  while IFS= read -r s; do
    case "$s" in merge.*) ;; *) continue ;; esac
    r="$(git config --get "$s.recursive" 2>/dev/null)" || r=""
    [ -n "$r" ] && named="${named}merge.$r"$'\n'
  done <<< "$out"
  printf '%s' "${named#$'\n'}"
}

# Where git check-attr gives the listed files one of git's own merge drivers (union, binary, text,
# text through the attribute set with no value, or binary through -merge), the sentence that says
# no command is given: the attribute as git gave it, and the lines that hold it in the attributes
# files git reads for those files. A line is matched as text, so it holds the attribute and may
# be a rule for another file. Where a file has no merge attribute and merge.default names one of
# git's own, the sentence names that setting, which is what names the driver. Nothing where the
# files are given none of git's own.
ps__own_rule_words() {   # $1 = what ps__attr_named printed  $2 = the files, one a line
  local s a attrs="" said="" dflt="" given="" what="what was found here" top d p f line list="" rules="" n=0 IFS=$' \t\n'
  case $'\n'"$1"$'\n' in
    *$'\n'merge.unspecified$'\n'*) dflt="$(git config --get merge.default 2>/dev/null)" || dflt="" ;;
  esac
  case "$dflt" in union|binary|text|set) ;; *) dflt="" ;; esac
  while IFS= read -r s; do
    case "$s" in
      # Named by merge.default, not by an attribute: "set" there is a driver's name like any other.
      "merge.$dflt") ;;
      merge.union|merge.binary|merge.text) attrs="$attrs merge=${s#merge.}"; said="${said:+$said and }merge=${s#merge.}" ;;
      merge.unset) attrs="$attrs -merge"; said="${said:+$said and }-merge" ;;
      merge.set) attrs="$attrs merge"; said="${said:+$said and }merge with no value" ;;
    esac
  done <<< "$1"
  case "$dflt" in union|binary|text) ;; *) dflt="" ;; esac
  [ -n "$attrs$dflt" ] || return 0
  top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""
  if [ -n "$top" ]; then
    list="$top/.gitattributes"$'\n'
    while IFS= read -r d; do [ -n "$d" ] && list="$list$top/$d/.gitattributes"$'\n'; done <<< "$(ps__attr_folders "$2")"
  fi
  p="$(ps__git_file info/attributes)" && list="$list$p"$'\n'
  p="$(ps__attr_global)" && list="$list$p"$'\n'
  p="$(ps__attr_system)" && list="$list$p"$'\n'
  while IFS= read -r f; do
    [ -n "$f" ] && [ -f "$f" ] && [ -r "$f" ] || continue
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line//[[:cntrl:]]/ }"
      case "${line#"${line%%[![:space:]]*}"}" in "#"*|"") continue ;; esac
      for a in $attrs; do
        case " $line " in *[[:space:]]"$a"[[:space:]]*) ;; *) continue ;; esac
        n=$((n+1))
        if [ "$n" -le 5 ]; then
          case "$f" in "$top"/*) p="${f#"$top"/}" ;; *) p="$f" ;; esac
          rules="${rules:+$rules; }$p: $line"
        fi
        break
      done
    done < "$f"
  done <<< "$list"
  if [ "$n" -gt 5 ]; then rules="by a rule in an attributes file ($rules; and $((n-5)) more such lines)"
  elif [ "$n" -gt 0 ]; then rules="by a rule in an attributes file ($rules)"
  else rules="by a rule that was not found in an attributes file here"; fi
  [ -n "$said" ] && given="git check-attr gives them $said, which one of git's own merge drivers handles, $rules"
  if [ -n "$dflt" ]; then
    given="${given:+$given, and }for a file git check-attr gives no merge attribute the setting merge.default names $dflt, which one of git's own merge drivers handles"
    # merge.default is itself among what was found here, and unsetting it would change the merge.
    what="a merge driver or a filter found here"
  fi
  printf '%s\n' "No command is given, because none of the merge drivers and filters found here is used for those files: $given, so unsetting $what would change nothing."
}

# The commands, or why there are none, for each merge driver and filter set here that the listed
# files use, and for every one set here where that cannot be told or none of them is named. Where
# none of them is named and the files are given one of git's own merge drivers, no command.
ps__unset_all_words() {   # $1 = the files the two merges give differently, one a line, or nothing
  local keys k name s all="" named use="" told=1
  keys="$(git config --name-only --get-regexp '^merge\..+\.driver$' 2>/dev/null)" || keys=""
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    name="${k#merge.}"; name="${name%.driver}"
    case $'\n'"$all" in *$'\n'"merge.$name"$'\n'*) continue ;; esac
    all="${all}merge.$name"$'\n'
  done <<< "$keys"
  keys="$(git config --name-only --get-regexp '^filter\..+\.(clean|smudge|process)$' 2>/dev/null)" || keys=""
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    name="${k#filter.}"; name="${name%.*}"
    case $'\n'"$all" in *$'\n'"filter.$name"$'\n'*) continue ;; esac
    all="${all}filter.$name"$'\n'
  done <<< "$keys"
  [ -n "$all" ] || return 0
  named="$(ps__attr_named "${1:-}")" || told=0
  if [ "$told" = 1 ]; then
    while IFS= read -r s; do
      case $'\n'"$named"$'\n' in *$'\n'"$s"$'\n'*) use="$use$s"$'\n' ;; esac
    done <<< "${all%$'\n'}"
  fi
  if [ -z "$use" ]; then
    if [ "$told" = 1 ]; then
      s="$(ps__own_rule_words "$named" "${1:-}")"
      if [ -n "$s" ]; then printf '%s\n' "$s"; return 0; fi
      printf '%s\n' "git check-attr merge filter names none of the merge drivers and filters found here for those files, so which one has to be unset is not known, and each one found is covered below."
    else
      printf '%s\n' "Which merge driver or filter is used for the files the two merges give differently could not be told from here, so which one has to be unset is not known, and each one found is covered below."
    fi
    use="$all"
  elif [ "$use" != "$all" ]; then
    printf '%s\n' "Only the merge drivers and filters those files use, as git check-attr merge filter and merge.default give them, are covered below. The others found here are left as they are."
  fi
  while IFS= read -r s; do
    case "$s" in
      merge.*) ps__unset_words merge "${s#merge.}" "merge driver" ;;
      filter.*) ps__unset_words filter "${s#filter.}" "filter" ;;
    esac
  done <<< "${use%$'\n'}"
  return 0
}

# ---- what each refusal says after its first line ----
ps__merged_refusal_rest() {   # $1 = the files the two merges give differently, one a line, or nothing
  local names="${1:-}" found
  found="$(ps__local_merge_settings "$names")"
  if [ -n "$found" ]; then printf 'Found here, each of which can do that: %s.\n' "$found"
  else printf 'Which setting it is could not be told from here.\n'; fi
  [ -n "$names" ] && printf 'Files the two merges give differently: %s\n' "$(tr '\n' ' ' <<< "$names")"
  ps__unset_all_words "$names"
  printf '%s\n' "What to do: remove or disable what does it for this push, then push again, and put it back afterwards if you use it. To look: git config --show-origin --get-regexp '^(merge|diff|filter|attr)\\.' lists merge drivers, filters, merge settings and attr.tree with the file each is set in; git check-attr -a -- <file> shows the attributes a file is given. $(ps__attr_places) $(ps__history_places)"
}

ps__history_refusal_rest() {
  local found todo
  found="$(ps__local_history_settings found)"
  todo="$(ps__local_history_settings remedy)"
  if [ -n "$found" ]; then
    printf 'Found here, each of which can do that: %s.\n' "$found"
    printf 'What to do: take it away for this push. %s Then push again, and put back afterwards what you still use.\n' "$todo"
  else
    printf 'Which setting it is could not be told from here.\n'
    printf 'What to do: find what makes git answer differently in this checkout and take it away for this push. To look: %s Then push again.\n' "$(ps__history_places)"
  fi
}
