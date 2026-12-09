#!/usr/bin/env bash
# touched-suites.sh: the one reading of which suites a change touches (claude-config#3312, #4432).
# Source it; it defines two functions and sets nothing.
#
# The merge helper runs the suites the checks left untested that a pull request touches, and
# claude-sync's receive runs the installed suites the files a pull wrote touch. Both read the rule
# here, so the two cannot come to decide differently about one change (L370).
#
# THE RULE: a suite is touched when its own file changed, or when it names a changed file as a path,
# a slash and then the file's key, followed by no further name character. A file's key is the
# shortest end of its path that no other path in the tree has (b-code.sh for hooks/lib/b-code.sh,
# one/register.ts for mods/one/register.ts). A mention in a fixture counts as well, which runs more,
# never less. What it cannot see is a suite that reaches code without naming it (a glob, a scan of
# every file). A file no suite can name alone has an empty key and is listed for the caller to say
# or act on: one whose whole path ends another's (DESIGN.md beside payload/DESIGN.md), and one that
# is not in the tree at all.
#
#   touched_suites_keys <tree> <files> [<mark>]
#       each file as <file><TAB><key><TAB><mark>, the key named against the tree's paths, one a line.
#   touched_suites_pick <dir> <scan root> <the change, as a noun phrase>
#       reads, in <dir>: tree (the paths of the tree the change left), changed (its changed files),
#       deleted (its deleted files; absent or empty for none), tree.base (the tree those were deleted
#       from, needed only when deleted holds any), paths (the candidate suites, each a path under
#       <scan root>). Writes there: keys, chosen (<suite><TAB><why>, sorted), and cannot (<file><TAB>
#       <"deleted" or empty>). <why> is "changed by <the change>" or "names <file>", with ", which
#       <the change> deletes" for a deleted file. Returns 2 when the changed files could not be named,
#       3 when the deleted ones could not, 4 when the suites could not be read; 0 otherwise.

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

touched_suites_pick(){
  local d="$1" root="${2%/}/" by="$3" s
  touched_suites_keys "$d/tree" "$d/changed" > "$d/keys" || return 2
  if [ -s "$d/deleted" ]; then
    touched_suites_keys "$d/tree.base" "$d/deleted" deleted >> "$d/keys" || return 3
  fi
  awk -F'\t' '$2 == "" { print $1 "\t" $3 }' "$d/keys" > "$d/cannot" || return 4
  awk -v why="changed by $by" 'FILENAME == ARGV[1] { own[$0] = 1; next } ($0 in own) { print $0 "\t" why }' "$d/changed" "$d/paths" > "$d/chosen" || return 4
  : > "$d/scan"
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    grep -qxF -- "$s" "$d/changed" || printf '%s\n' "$root$s" >> "$d/scan"
  done < "$d/paths"
  if [ -s "$d/scan" ]; then
    # One awk over every suite still to judge: its first line naming a key, as /<key> followed by no
    # name character, chooses it, naming the file.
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
        } }' "$d/keys" >> "$d/chosen" || return 4
  fi
  LC_ALL=C sort -o "$d/chosen" "$d/chosen" || return 4
}
