#!/usr/bin/env bash

touched_suites_keys(){
  awk -F/ -v mark="${3:-}" '
    FILENAME == ARGV[1] { tree[++nt] = $0; there[$0] = 1; next }
    { ch = $0; n = split(ch, c, "/"); key = ""
      for (k = 1; k <= n && key == "" && (ch in there); k++) {
        suf = c[n - k + 1]; for (j = n - k + 2; j <= n; j++) suf = suf "/" c[j]
        hits = 0; for (i = 1; i <= nt; i++) if (tree[i] == suf || substr(tree[i], length(tree[i]) - length(suf)) == "/" suf) hits++
        if (hits == 1) key = suf
      }
      print ch "\t" key "\t" mark }' "$1" "$2"
}

touched_suites_parts(){
  awk '
    FILENAME == ARGV[1] {
      there[$0] = 1
      if (match($0, /-part[0-9]+\.sh$/)) cut[substr($0, 1, RSTART - 1) ".sh"] = 1
      next
    }
    $0 == "" { next }
    {
      if (match($0, /-part[0-9]+\.sh$/)) {
        b = substr($0, 1, RSTART - 1) ".sh"
        if (b in there) { print $0 "\t" b "\t" substr($0, RSTART + 5, RLENGTH - 8); next }
      }
      if ($0 in cut) print $0 "\t" $0 "\t1"
    }' "$1" "$2"
}

touched_suites_beside(){
  local parts
  parts="$(touched_suites_parts "$1" "$2")" || return 1
  printf '%s\n' "$parts" | awk -F'\t' 'FILENAME == ARGV[1] { have[$0] = 1; next } $2 != "" && !($2 in have) && !said[$2]++ { print $2 }' "$2" -
}

touched_suites_whole(){
  awk -F'\t' '
    FILENAME == ARGV[1] { suite[$1] = $2; suite[$2] = $2; next }
    FILENAME == ARGV[2] {
      if ($1 == "" || ($1 in why)) next
      why[$1] = $2
      if (!($1 in suite) || $2 ~ /^runs with /) next
      s = suite[$1]
      if ($1 == s || !(s in lead) || (lead[s] != s && ($1 "") < (lead[s] ""))) lead[s] = $1
      next
    }
    $0 == "" { next }
    ($0 in why) { print $0 "\t" why[$0]; next }
    ($0 in suite) && (suite[$0] in lead) {
      l = lead[suite[$0]]
      print $0 "\truns with " l ", a part of the same suite, which " (why[l] ~ /^names / ? "" : "is ") why[l]
    }' "$1" "$2" "$3"
}

touched_suites_pick(){
  local d="$1" root="${2%/}/" by="$3" s
  touched_suites_keys "$d/tree" "$d/changed" > "$d/keys" || return 2
  if [ -s "$d/deleted" ]; then
    touched_suites_keys "$d/tree.base" "$d/deleted" deleted >> "$d/keys" || return 3
  fi
  awk -F'\t' '$2 == "" { print $1 "\t" $3 }' "$d/keys" > "$d/cannot" || return 4
  cat "$d/paths" "$d/changed" > "$d/pick.concerned" || return 4
  cat "$d/tree" > "$d/pick.tree-was" || return 4
  if [ -s "$d/deleted" ]; then
    cat "$d/deleted" >> "$d/pick.concerned" || return 4
    cat "$d/deleted" >> "$d/pick.tree-was" || return 4
  fi
  touched_suites_parts "$d/pick.tree-was" "$d/pick.concerned" > "$d/pick.parts" || return 4
  { cat "$d/paths" && touched_suites_beside "$d/tree" "$d/paths"; } > "$d/pick.judged" || return 4
  awk -v why="changed by $by" '$0 != "" { print $0 "\t" why }' "$d/changed" > "$d/pick.hits" || return 4
  if [ -s "$d/deleted" ]; then
    awk -F'\t' -v why="deleted by $by" 'FILENAME == ARGV[1] { part[$1] = 1; next } ($0 in part) { print $0 "\t" why }' "$d/pick.parts" "$d/deleted" >> "$d/pick.hits" || return 4
  fi
  : > "$d/scan"
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    grep -qxF -- "$s" "$d/changed" || printf '%s\n' "$root$s" >> "$d/scan"
  done < "$d/pick.judged"
  if [ -s "$d/scan" ]; then
    tr '\n' '\0' < "$d/scan" | xargs -0 awk -F'\t' -v root="$root" -v by="$by" '
      FILENAME == ARGV[1] { if ($2 != "") { key[++nk] = "/" $2; file[nk] = $1 ($3 == "deleted" ? ", which " by " deletes" : "") }; next }
      FNR == 1 { done = 0 }
      done { next }
      { for (i = 1; i <= nk && !done; i++) {
          line = $0
          while ((at = index(line, key[i])) > 0) {
            nx = substr(line, at + length(key[i]), 1)
            if (nx !~ /[A-Za-z0-9_.-]/) { print substr(FILENAME, length(root) + 1) "\tnames " file[i]; done = 1; break }
            line = substr(line, at + 1)
          }
        } }' "$d/keys" >> "$d/pick.hits" || return 4
  fi
  touched_suites_whole "$d/pick.parts" "$d/pick.hits" "$d/paths" > "$d/chosen" || return 4
  LC_ALL=C sort -o "$d/chosen" "$d/chosen" || return 4
}
