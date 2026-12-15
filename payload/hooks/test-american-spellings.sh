#!/usr/bin/env bash
# test-american-spellings.sh: the rule files a session reads hold American spellings only
# (claude-config#3954). A British form in a file every session reads is an example of the opposite
# of the rule, and an example outweighs the instruction beside it.
#
# What it holds: every Markdown file under skills/ in a skill this repository wrote. A skill copied
# whole from someone else's published text keeps its author's spelling (COPIED_SKILLS below).
# The shared CLAUDE.md and the lessons library LESSONS.md are held too (HELD_FILES).
# Code files inside skills are not scanned: their British forms are mostly identifiers, keys and
# strings other code matches, which stay as written.
#
# What it never flags: text inside backticks or a fenced code block (a value another system spells
# its own way, or a name in code), text inside double quotation marks (a quotation stays as said),
# a URL, and the phrases in EXEMPT, each with its reason.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$ROOT/.." && pwd)"
# The files held are the repository's. The installed copy can carry skills this repository never
# wrote, so there the suite says it did not run rather than judging files it does not own.
if [ ! -f "$REPO/claude-sync" ] || [ ! -d "$REPO/payload" ]; then
  printf 'SUITE-NOT-RUN %s\n' "needs the repository above it, and $REPO is not one"
  echo "passed: 0, failed: 0"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 2
fi

# Skills that are copies of someone else's published text, left whole. Each names its source.
COPIED_SKILLS="animation-performance	names Emil Kowalski as the source of its knowledge
break-ui	names Emil Kowalski as the source of its standards
browse	Browserbase's skill, MIT license and upstream homepage in its frontmatter
emil-design-eng	encodes Emil Kowalski's published philosophy, named in its description
find-animation-opportunities	names Emil Kowalski as the source of its knowledge
impeccable	versioned upstream skill, Apache 2.0 license in its frontmatter
mobile-native	names Emil Kowalski as the source of its knowledge
review-animations	names Emil Kowalski as the source of its standards"

# Files held beyond the skills, relative to the payload, one per line.
HELD_FILES="CLAUDE.md
LESSONS.md"

# A phrase that must keep a British form on a line the scan cannot judge by itself.
# path relative to the payload <TAB> exact phrase <TAB> reason
EXEMPT="skills/dan-wright-brand-voice/SKILL.md	Chain Theatre	a client's name, spelled as the company spells it
LESSONS.md	Underbelly Theatre Company	a company's name, spelled as the company spells it (L194)
LESSONS.md	Google's status cancelled	Google Calendar's event status value, spelled as Google spells it (L745)
LESSONS.md	is reported as cancelled	GitHub Actions' status value, spelled as GitHub spells it (L853)
LESSONS.md	reports as cancelled	the same value in the short form of L853
LESSONS.md	gated on not cancelled	the same value as the condition an alert tests, in L853 and its short form
LESSONS.md	the cancelled status	the same value named as a status, in L853"

# Read with `read`, not inside a command substitution: the macOS bash misparses the backticks in
# the script when they sit inside one.
SCANNER=""
IFS= read -r -d '' SCANNER <<'PERL' || true
use strict; use warnings; no warnings 'utf8';
# Prints "path:line: word" for every British form, and "STALE path phrase" for an exemption that
# matched nothing, so the list cannot outlive the line it was written for.
my $root = $ENV{AS_ROOT} // '';
my (%ex, %seen);
for (split /\n/, ($ENV{AS_EXEMPT} // '')) {
  my ($p, $ph) = split /\t/; next unless defined $ph && length $ph;
  push @{$ex{$p}}, $ph;
}
my $pre = qr/(?:un|re|mis|dis|de|pre|non|over|under|sub|well-)?/i;
my $ise = qr/(?:organ|recogn|real|summar|synchron|author|normal|categor|raster|crystall|optim|priorit|initial|serial|minim|maxim|final|standard|custom|visual|emphas|apolog|util|memor|special|general|capital|central|local|sanit|token|parametr|character|critic|digit|familiar|harmon|legitim|mobil|modern|monet|neutral|personal|polar|random|rational|stabil|steril|subsid|symbol|theor|trivial|vector|virtual|material|formal|global|internal|external|equal|penal|item|fantas|idol|italic|public|romantic|social|human|commercial|contextual|conceptual|demon|dramat|energ|galvan|homogen|magnet|mechan|mesmer|metabol|moral|national|ostrac|oxid|plagiar|pressur|radical|regular|revital|satir|scandal|sensit|anonym|colon|canonical|vandal|hospital|institutional|jeopard|agon|patron|scrutin|sympath|terror|immun|marginal|fertil|memo|parameter)is(?:e|es|ed|ing|er|ers|ation|ations|able|ably)/i;
my $our = qr/(?:behaviour(?:s|al|ally)?|colour(?:s|ed|ful|fully|ing|ings|less|ise|ised)?|favour(?:s|ed|ing|able|ably|ite|ites|itism)?|honour(?:s|ed|ing|able|ably)?|labour(?:s|ed|ing|er|ers)?|neighbour(?:s|ing|hood|hoods|ly)?|harbour(?:s|ed|ing)?|humour(?:s|ed|ing|less)?|flavour(?:s|ed|ing|ings|less)?|rumour(?:s|ed)?|endeavour(?:s|ed|ing)?|armour(?:s|ed)?|odour(?:s|less)?|vigour|rigour|savour(?:s|ed|ing|y)?|parlour(?:s)?|clamour(?:s|ed|ing)?|saviour(?:s)?|vapour(?:s)?|splendour|candour|valour|tumour(?:s)?)/i;
my $ll = qr/(?:cancel|label|model|travel|signal|level|fuel|total|channel|tunnel|marshal|counsel|dial|funnel|quarrel|rival|shovel|swivel|panel|parcel|pencil|enamel|equal|barrel|bevel|chisel|grovel|marvel|jewel|initial|libel|pedal|snorkel|duel|ravel|revel|yodel)l(?:ed|ing|er|ers)/i;
my $other = qr/(?:analys(?:e|ed|ing|er|ers)|paralys(?:e|ed|ing)|catalogue(?:s|d)?|analogue(?:s)?|centre(?:s|d)?|centring|(?:centi|milli|kilo)?metre(?:s)?|litre(?:s)?|theatre(?:s)?|fibre(?:s)?|calibre(?:s)?|sombre|spectre(?:s)?|lustre|sabre(?:s)?|meagre|manoeuvr[a-z]*|defence(?:s)?|offence(?:s)?|licence(?:s|d)?|pretence(?:s)?|grey(?:s|ed|er|est|ish|ing|ness|scale)?|judgement(?:s|al)?|acknowledgement(?:s)?|programme(?:s|d)?|cheque(?:s)?|tyre(?:s)?|aluminium|ageing|practis(?:e|ed|es|ing)|sceptic(?:s|al|ally|ism)?|plough[a-z]*|mould(?:s|ed|ing|y)?|artefact(?:s)?|learnt|focuss(?:ed|es|ing)|benefitt(?:ed|ing)|targett(?:ed|ing)|marvellous|jewellery|woollen|fulfil(?:s|ment|ments)?|enrol(?:s|ment|ments)?|instalment(?:s)?|skilful(?:ly)?|wilful(?:ly)?|distil(?:s)?|instil(?:s)?|cosy|moustache(?:s)?|pyjamas|kerb(?:s)?)/i;
my $re = qr/(?<![A-Za-z0-9_\/.])($pre(?:$ise|$our|$ll|$other))(?![A-Za-z0-9_\/])/;
my $bad = 0;
for my $f (@ARGV) {
  my $fh;
  unless (open $fh, '<:encoding(UTF-8)', $f) { print "UNREADABLE $f\n"; $bad++; next }
  (my $rel = $f) =~ s/^\Q$root\E\/?//;
  my ($fence, $n) = (0, 0);
  while (my $l = <$fh>) {
    $n++;
    if ($l =~ /^\s*(?:```|~~~)/) { $fence = !$fence; next }
    next if $fence;
    for my $ph (@{$ex{$rel} || []}) { $seen{"$rel\t$ph"}++ if $l =~ s/\Q$ph\E//g }
    $l =~ s/`[^`]*`//g;
    $l =~ s/"[^"]*"//g;
    $l =~ s/\x{201C}[^\x{201D}]*\x{201D}//g;
    $l =~ s{\b[a-z][a-z0-9+.-]*://\S+}{}gi;
    while ($l =~ /$re/g) { print "$rel:$n: $1\n"; $bad++ }
  }
  close $fh;
}
for my $p (sort keys %ex) {
  next unless grep { $_ eq "$root/$p" || $_ eq $p } @ARGV;
  for my $ph (@{$ex{$p}}) { unless ($seen{"$p\t$ph"}) { print "STALE $p $ph\n"; $bad++ } }
}
exit($bad ? 1 : 0);
PERL

# scan <root> <exempt list> <file>...: one perl process for every file, one pass per file.
scan(){ local root="$1" ex="$2"; shift 2; AS_ROOT="$root" AS_EXEMPT="$ex" perl -e "$SCANNER" "$@"; }

# held_files <payload root>: the files this suite holds, one per line.
held_files(){
  local root="$1" d name skip
  for d in "$root"/skills/*/; do
    name="$(basename "$d")"
    skip="$(printf '%s\n' "$COPIED_SKILLS" | awk -F'\t' -v n="$name" '$1 == n { print "y" }')"
    [ -n "$skip" ] && continue
    find "$d" -type f -name '*.md' -not -path '*/node_modules/*'
  done | LC_ALL=C sort
  [ -n "$HELD_FILES" ] && printf '%s\n' "$HELD_FILES" | sed "s|^|$root/|"
  return 0
}

pass=0; fail=0
check_eq(){ # check_eq <name> <expected> <actual>
  if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; echo "  expected: $2"; echo "  actual:   $3"; fi
}
TMP="$(mktemp -d "${TMPDIR:-/tmp}/american-spellings.XXXXXXXX")"; trap 'rm -rf "$TMP"' EXIT

# A British form is flagged, by file, line and word, and the scan fails.
printf 'line one is fine\nthe behaviour of a guard, and its colour\n' > "$TMP/british.md"
out="$(scan "$TMP" "" "$TMP/british.md")"; rc=$?
want="$(printf 'british.md:2: behaviour\nbritish.md:2: colour')"
check_eq "a British form is named with its file, line and word" "$want" "$out"
check_eq "and the scan fails on it" 1 "$rc"

# Every family the rule names is caught.
printf 'organised recognise summarised optimisation labelled cancelling modelled signalling grey judgement catalogue centre theatre licence defence analysed acknowledgement programme unlabelled neighbouring realisable memoised parameterised\n' > "$TMP/families.md"
out="$(scan "$TMP" "" "$TMP/families.md" | wc -l | tr -d ' ')"
check_eq "every British family in the list is caught, one hit per word" 23 "$out"

# Words that are American already, or the same in both, are never flagged.
printf 'cancellation realistic optimistic optimism raise otherwise advise exercise surprise license licensed practice dialogue compromise analysis analyses theater programmer totally installed controlled organism enterprise expertise premise revise promise precise concise noise paradise demise televise\n' > "$TMP/american.md"
out="$(scan "$TMP" "" "$TMP/american.md")"; rc=$?
check_eq "American and shared words are not flagged" "" "$out"
check_eq "and the scan passes on them" 0 "$rc"

# Text inside backticks or a fenced block is a value or a name in code, and stays as written.
printf 'the status is `cancelled` here\n```\nconst colour = "grey";\n```\n~~~\nbehaviour\n~~~\n' > "$TMP/code.md"
out="$(scan "$TMP" "" "$TMP/code.md")"
check_eq "backticks and fenced blocks are not flagged" "" "$out"

# A quotation stays as said, straight or curly quotes.
printf 'Dan said "the behaviour is organised" and \xe2\x80\x9cits colour\xe2\x80\x9d stays\n' > "$TMP/quote.md"
out="$(scan "$TMP" "" "$TMP/quote.md")"
check_eq "quoted text is not flagged" "" "$out"

# A URL is another system's spelling.
printf 'see https://example.com/colour-guide for more\n' > "$TMP/url.md"
out="$(scan "$TMP" "" "$TMP/url.md")"
check_eq "a URL is not flagged" "" "$out"

# A word inside a path or an identifier is not a word of prose.
printf 'run tools/colour-check.sh and read is_labelled_id\n' > "$TMP/ident.md"
out="$(scan "$TMP" "" "$TMP/ident.md")"
check_eq "a word inside a path or identifier is not flagged" "" "$out"

# An exempt phrase is not flagged, the rest of its line still is, and a stale entry fails.
printf 'clients include Chain Theatre and others, in colour\n' > "$TMP/exempt.md"
out="$(scan "$TMP" "exempt.md	Chain Theatre	a name" "$TMP/exempt.md")"
check_eq "an exempt phrase is skipped and the rest of the line is still read" "exempt.md:1: colour" "$out"
printf 'nothing here\n' > "$TMP/stale.md"
out="$(scan "$TMP" "stale.md	Chain Theatre	a name" "$TMP/stale.md")"; rc=$?
check_eq "an exemption matching nothing is named as stale" "STALE stale.md Chain Theatre" "$out"
check_eq "and fails the scan" 1 "$rc"

# A copied skill is left whole; a skill written here is held.
mkdir -p "$TMP/tree/skills/browse" "$TMP/tree/skills/mine/references"
printf 'its colour\n' > "$TMP/tree/skills/browse/SKILL.md"
printf 'its colour\n' > "$TMP/tree/skills/mine/SKILL.md"
printf 'organised\n' > "$TMP/tree/skills/mine/references/more.md"
printf 'colour = 1\n' > "$TMP/tree/skills/mine/tool.py"
files="$(HELD_FILES="" held_files "$TMP/tree" | sed "s|^$TMP/tree/||")"
want="$(printf 'skills/mine/SKILL.md\nskills/mine/references/more.md')"
check_eq "a copied skill is not held, and a skill written here is, Markdown only" "$want" "$files"

# A file named in HELD_FILES is held and scanned like a skill's file.
printf 'the behaviour\n' > "$TMP/tree/CLAUDE.md"
files="$(HELD_FILES="CLAUDE.md" held_files "$TMP/tree" | sed "s|^$TMP/tree/||" | tail -n 1)"
check_eq "a file named in HELD_FILES is held" "CLAUDE.md" "$files"
out="$(scan "$TMP/tree" "" "$TMP/tree/CLAUDE.md")"
check_eq "and a British form in it is named" "CLAUDE.md:1: behaviour" "$out"

# Every copied skill named is still a skill here, so the list cannot hide a new one by its name.
missing=""
while IFS="$(printf '\t')" read -r name _; do
  [ -n "$name" ] || continue
  [ -f "$ROOT/skills/$name/SKILL.md" ] || missing="$missing $name"
done <<COPIED
$COPIED_SKILLS
COPIED
check_eq "every copied skill named exists" "" "$missing"

# THE REAL FILES: no British form in anything held.
held="$(held_files "$ROOT")"
count="$(printf '%s\n' "$held" | grep -c .)"
check_eq "the held file list is not empty" "yes" "$([ "${count:-0}" -gt 20 ] && echo yes || echo "only ${count:-0} files")"
printf '%s\n' "$held" > "$TMP/held.txt"
check_eq "the shared rule file CLAUDE.md is held" "yes" "$(grep -qxF "$ROOT/CLAUDE.md" "$TMP/held.txt" && echo yes || echo no)"
check_eq "the lessons library LESSONS.md is held" "yes" "$(grep -qxF "$ROOT/LESSONS.md" "$TMP/held.txt" && echo yes || echo no)"
out="$(printf '%s\n' "$held" | tr '\n' '\0' | AS_ROOT="$ROOT" AS_EXEMPT="$EXEMPT" xargs -0 perl -e "$SCANNER")"; rc=$?
check_eq "the held files hold no British spelling (write it the American way, or see EXEMPT)" "" "$out"
# A scan that stopped early prints nothing, which would read as clean without this.
check_eq "the scan of the held files ran to its end" 0 "$rc"

echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
