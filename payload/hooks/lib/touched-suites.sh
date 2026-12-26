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

touched_suites_facts(){
  tr '\n' '\0' | LC_ALL=C xargs -0 awk -v root="${2%/}/" '
    function word(s,   n, i, c, st, top, opened) {
      n = length(s); st = ""; opened = 0
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1); top = substr(st, length(st), 1)
        if (top == "\047") { if (c == "\047") st = substr(st, 1, length(st) - 1); continue }
        if (c == "\\") { i++; continue }
        if (c == "\"" && top == "\"") { st = substr(st, 1, length(st) - 1); continue }
        if (c == "\"" || (c == "\047" && top != "\"")) { if (st == "") opened = i; st = st c; continue }
        if (c == "$" && substr(s, i + 1, 1) == "(") { if (st == "") opened = i; st = st ")"; i++; continue }
        if (c == "$" && substr(s, i + 1, 1) == "{") { if (st == "") opened = i; st = st "}"; i++; continue }
        if (c == "(" && top == ")") { st = st ")"; continue }
        if (c != "" && c == top) { st = substr(st, 1, length(st) - 1); continue }
        if (st == "" && c ~ /[ \t;&|()<>]/) break
      }
      took = (st != "" && opened > 1) ? opened - 1 : i - 1; s = substr(s, 1, took)
      gsub(/[$][{][^{}%#:]*[%#][^{}]*[}]/, "", s); gsub(/["\047\\]/, "", s)
      return s
    }
    function sh_name(s,   name) {
      name = ""
      while (match(s, /[A-Za-z0-9_.-]+(\/[A-Za-z0-9_.-]+)*\.sh/)) { name = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH) }
      return name
    }
    function say(kind, what) { if (!((kind, what) in said)) { said[kind, what] = 1; print kind "\t" me "\t" what } }
    function edges_from(kind, list, tail,   n, i, w) {
      n = split(list, w, " ")
      for (i = 1; i <= n; i++) if ((w[i] tail) ~ /\.sh$/) say(kind, w[i] tail)
    }
    function edges_for(kind, name, tail) { wanted[name, kind, tail] = 1; if (name in words) edges_from(kind, words[name], tail) }
    function gives(name, list,   k, w) {
      words[name] = words[name] " " list
      for (k in wanted) { split(k, w, SUBSEP); if (w[1] == name) edges_from(w[2], list, w[3]) }
    }
    function edge(kind, rest,   tok, n, name) {
      tok = word(rest)
      if (tok !~ /^[$][{]?[0-9]+[}]?$/) { point(kind, tok); return }
      gsub(/[^0-9]/, "", tok); n = index(rest, "\047"); if (!n) return
      rest = substr(rest, n + 1)
      for (n = 0; n <= tok + 0; n++) { sub(/^[ \t]+/, "", rest); name = word(rest); if (!took) return; rest = substr(rest, took + 1) }
      point(kind, name)
    }
    function point(kind, tok,   name, tail) {
      if (tok ~ /(^|\/)[$][{]?[A-Za-z_][A-Za-z0-9_]*[}]?(\.sh)?$/) {
        tail = (tok ~ /\.sh$/) ? ".sh" : ""
        while (match(tok, /[$][{]?[A-Za-z_][A-Za-z0-9_]*/)) { name = substr(tok, RSTART, RLENGTH); tok = substr(tok, RSTART + RLENGTH) }
        gsub(/[${]/, "", name); edges_for(kind, name, tail); return
      }
      tok = sh_name(tok)
      if (tok != "") say(kind, tok)
    }
    FILENAME == ARGV[1] { split($0, f, "\t"); if (f[2] != "") { key[++nk] = "/" f[2] }; next }
    FNR == 1 { me = substr(FILENAME, length(root) + 1); split("", said); split("", words); split("", wanted) }
    { code = ($0 !~ /^[ \t]*#/); sources = 0 }
    code && match($0, /(^|[ \t;])for [A-Za-z_][A-Za-z0-9_]* in /) {
      list = substr($0, RSTART + RLENGTH); name = substr($0, RSTART, RLENGTH)
      sub(/^.*for /, "", name); sub(/ in $/, "", name); sub(/;.*$/, "", list); gsub(/["\047]/, "", list)
      gives(name, list)
    }
    code && index($0, ".sh") {
      rest = $0
      while (match(rest, /(^|[ \t;(])[A-Za-z_][A-Za-z0-9_]*=/)) {
        name = substr(rest, RSTART, RLENGTH); gsub(/[ \t;(=]/, "", name); rest = substr(rest, RSTART + RLENGTH)
        if (!index(rest, ".sh")) break
        list = sh_name(word(rest))
        if (list != "") gives(name, list)
      }
    }
    code && (index($0, ". ") || index($0, "source")) {
      rest = $0
      while (match(rest, /(^|[;&|{( \t]|[ \t]-[a-z]*c[ \t]+["\047])(\.|source)[ \t]+/)) {
        handed = (substr(rest, RSTART, RLENGTH) ~ /["\047]/); rest = substr(rest, RSTART + RLENGTH)
        if (!handed && word(rest) !~ /^[$][{]?[0-9]+[}]?$/) sources = 1
        edge("sources", rest)
      }
    }
    code && index($0, "exec") {
      rest = $0
      while (match(rest, /(^|[;&|{( \t])exec[ \t]+(bash|sh)[ \t]+/)) { rest = substr(rest, RSTART + RLENGTH); edge("becomes", rest) }
    }
    !index($0, "/") { next }
    { for (i = 1; i <= nk; i++) {
        line = $0; before = ""
        while ((at = index(line, key[i])) > 0) {
          before = before substr(line, 1, at - 1); line = substr(line, at)
          if (substr(line, length(key[i]) + 1, 1) !~ /[A-Za-z0-9_.-]/) {
            say("names", i)
            if (code && before ~ /([$][A-Za-z0-9_]+|[}")\047])[.]?(\/[A-Za-z0-9_.-]+)*$/) { say("drives", i); if (!sources) say("drives alone", i) }
          }
          before = before substr(line, 1, 1); line = substr(line, 2)
        }
      }
      for (name in words) if (code && match($0, "/[$][{]?" name "([^A-Za-z0-9_]|$)")) {
        n = split(words[name], w, " ")
        for (j = 1; j <= n; j++) for (i = 1; i <= nk; i++)
          if (("/" w[j]) == key[i] || substr("/" w[j], length(w[j]) + 2 - length(key[i])) == key[i]) { say("names", i); say("drives", i); say("drives alone", i) }
      } }' "$1"
}

touched_suites_pick(){
  local d="$1" root="${2%/}/" by="$3" s
  touched_suites_keys "$d/tree" "$d/changed" > "$d/keys" || return 2
  if [ -s "$d/deleted" ]; then
    touched_suites_keys "$d/tree.base" "$d/deleted" deleted >> "$d/keys" || return 3
  fi
  awk -F'\t' '$2 == "" { print $1 "\t" $3 }' "$d/keys" > "$d/cannot" || return 4
  awk -v why="changed by $by" 'FILENAME == ARGV[1] { own[$0] = 1; next } ($0 in own) { print $0 "\t" why }' "$d/changed" "$d/paths" > "$d/chosen" || return 4
  : > "$d/scan"; : > "$d/absent"; : > "$d/unread"; : > "$d/everywhere"; : > "$d/everywhere.sources"; : > "$d/pairs"
  awk 'NF && (FILENAME == ARGV[1] || /\.sh$/) && !seen[$0]++' "$d/paths" "$d/tree" > "$d/read" || return 4
  while IFS= read -r s; do
    if [ -r "$root$s" ]; then printf '%s\n' "$root$s" >> "$d/scan"; else printf '%s\n' "$s" >> "$d/absent"; fi
  done < "$d/read"
  awk 'FILENAME == ARGV[1] { gone[$0] = 1; next } NF && ($0 in gone) { exit 1 }' "$d/absent" "$d/paths" || return 4
  if [ -s "$d/keys" ] && [ -s "$d/scan" ]; then
    touched_suites_facts "$d/keys" "$root" < "$d/scan" > "$d/facts" || return 4
  else
    : > "$d/facts"
  fi
  awk -F'\t' -v d="$d" -v by="$by" '
    function hold(ends, p,   c, n, i, suf) {
      n = split(p, c, "/"); suf = ""
      for (i = n; i >= 1; i--) { suf = c[i] (suf == "" ? "" : "/" suf); ends[suf] = ends[suf] (ends[suf] == "" ? "" : "\t") p }
    }
    function resolve(ends, name,   c, n, i, j, suf) {
      n = split(name, c, "/")
      for (i = 1; i <= n; i++) {
        suf = c[i]; for (j = i + 1; j <= n; j++) suf = suf "/" c[j]
        if (suf in ends) return ends[suf]
      }
      return ""
    }
    function under(q,   todo, head, tail, p, n) {
      todo[1] = q; head = 1; tail = 1
      while (head <= tail) {
        p = todo[head++]
        for (n = 1; n <= out[p]; n++) if (!((p, n) in walked)) {
          walked[p, n] = 1; todo[++tail] = target[p, n]
          if (!(target[p, n] in everywhere)) listed[target[p, n]] = 1
        }
        n = split(missing[p], gone_too, "\t")
        for (; n >= 1; n--) listed[gone_too[n]] = 1
      }
    }
    function is_suite(p) { return p ~ /(^|\/)test-[^\/]*\.sh$/ && p !~ /(^|\/)[^\/]*fixtures\// }
    function why(i) { return file[i] (gone[i] ? ", which " by " deletes" : "") }
    function because(s, i, how) {
      if ((s, i) in paired) return
      paired[s, i] = 1; print s "\t" file[i] > (d "/pairs")
      if (!(s in done)) { done[s] = 1; print s "\t" how }
    }
    function judge(s,   todo, seen, first, head, tail, p, q, i, n) {
      for (i = 1; i <= nk; i++) if (((everywhere[file[i]] ? "drives alone" : "names"), s, i) in fact) because(s, i, "names " why(i))
      todo[1] = s; head = 1; tail = 1; seen[s] = 1
      while (head <= tail) {
        p = todo[head++]
        for (n = 1; n <= out[p]; n++) {
          q = target[p, n]
          if ((q in seen) || everywhere[q]) continue
          seen[q] = 1; first[q] = (p == s) ? q : first[p]; todo[++tail] = q
          if (q in at) because(s, at[q], "reaches " why(at[q]) (q == first[q] ? "" : " through " first[q]))
          for (i = 1; i <= nk; i++) if ((((q in suite) ? "names" : "drives"), q, i) in fact && !everywhere[file[i]]) because(s, i, "reaches " why(i) " through " first[q])
          if (q in absent) print s "\t" q > (d "/unread")
        }
      }
    }
    FILENAME == d "/tree" { if (is_suite($0)) suite[$0] = 1
      if ($0 ~ /\.sh$/) hold(ends, $0)
      next }
    FILENAME == d "/keys" && $3 == "deleted" { hold(lost, $1) }
    FILENAME == d "/keys" { if ($2 != "") { nk++; file[nk] = $1; gone[nk] = ($3 == "deleted"); at[$1] = nk }; next }
    FILENAME == d "/absent" { absent[$0] = 1; delete suite[$0]; next }
    FILENAME == d "/chosen" { done[$1] = 1; next }
    FILENAME == d "/facts" {
      if ($1 != "sources" && $1 != "becomes") { fact[$1, $2, $3] = 1; next }
      n = split(resolve(ends, $3), r, "\t")
      if (!n && (list = resolve(lost, $3)) != "") missing[$2] = missing[$2] (missing[$2] == "" ? "" : "\t") list
      for (i = 1; i <= n; i++) {
        if (r[i] == $2 || (($2, r[i]) in linked) || ($1 == "becomes" && !is_suite(r[i]))) continue
        linked[$2, r[i]] = 1; target[$2, ++out[$2]] = r[i]
        if ($1 == "sources" && ($2 in suite)) loads[r[i]]++
      }
      next }
    FILENAME == d "/paths" && !counted {
      counted = 1; for (s in suite) total++
      for (q in loads) if (total > 1 && loads[q] * 10 >= total * 9) { everywhere[q] = 1; print q > (d "/everywhere") }
      for (q in everywhere) under(q)
      for (q in listed) print q > (d "/everywhere.sources")
    }
    $0 != "" { judge($0) }
  ' "$d/tree" "$d/keys" "$d/absent" "$d/chosen" "$d/facts" "$d/paths" > "$d/picked" || return 4
  cat "$d/picked" >> "$d/chosen" || return 4
  LC_ALL=C sort -o "$d/chosen" "$d/chosen" || return 4
}

touched_suites_unsure(){
  awk -F'\t' 'FILENAME == ARGV[1] { chosen[$1] = 1; next } $1 != "" && !($1 in chosen) && !said[$1]++ { print $1 "\t" $2 }' "$1/chosen" "$1/unread"
}
