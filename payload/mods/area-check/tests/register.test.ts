import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { ANSWER_MS, DEADLINE_MS, DECIDE_TOOL, ISSUE_LIMIT, ISSUES_TTL_MS, RULE_VERSION, SWEEP_MS, UNREAD_TTL_MS, rankingKey, readingUse } from '../hooks/rules.ts'
import { commandWrites } from './mod-kit/hooks/writes.ts'
import { RETRY_WINDOW_MS } from '../hooks/unjudged.ts'
import { APP, ERRORS, HOME, ISSUES, KIT, LOG, OLD_QKEY, QKEY, REASON, SHA, SLACK, T0, TRACKED, askDan, bash, decide, edit, editFor, ghLists, growthReadLines, logsRun, refusal, said, world, type Issue, type R } from './world.ts'

// What mod-kit's reader of a shell command ($.modkit.writes) answered for each command these tests
// send, measured from the real reader with cwd /w/app (#2142). The world answers $.modkit.writes
// with this mod's byte for byte copy of that reader (tests/mod-kit/hooks/writes.ts), and the first
// test below holds the copy to these answers; the repository suite tests/test-area-check-shell-reader.sh
// holds mod-kit's own reader to them, against rules.ts.
const WRITES: Record<string, unknown> = {
  // #2254: a findings note, its text holding $PWD, *.ts and a question mark, to the installed spool
  // helper; the same note chained with a write, sent to a copy of the helper in a checkout, and the
  // helper's other subcommand. Written out in full, since the shell reader suite reads this block alone.
  // So each home path builds its root inline, ${'/Users'}, never from a constant outside the block,
  // which that suite would not have (#2754: no line here may hold a literal home path).
  'bash ~/.claude/hooks/lib/issue-spool.sh note . "reads $PWD and every *.ts file, so why?" "builder 2254"': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: '~/.claude/hooks/lib/issue-spool.sh', path: `${'/Users'}/dan/.claude/hooks/lib/issue-spool.sh`, args: [{ word: 'note', path: '/w/app/note' }, { word: '.', path: '/w/app' }, { word: 'reads $PWD and every *.ts file, so why?' }, { word: 'builder 2254', path: '/w/app/builder 2254' }] }] },
  'bash ~/.claude/hooks/lib/issue-spool.sh note . "reads $PWD and every *.ts file, so why?" "builder 2254" && sed -i \'\' \'s/a/b/\' src/lib/slack.ts': { files: [{ word: 'src/lib/slack.ts', path: '/w/app/src/lib/slack.ts', edits: true }], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: '~/.claude/hooks/lib/issue-spool.sh', path: `${'/Users'}/dan/.claude/hooks/lib/issue-spool.sh`, args: [{ word: 'note', path: '/w/app/note' }, { word: '.', path: '/w/app' }, { word: 'reads $PWD and every *.ts file, so why?' }, { word: 'builder 2254', path: '/w/app/builder 2254' }] }] },
  'bash ~/.claude/hooks/lib/issue-spool.sh note . "reads $PWD and every *.ts file, so why?" "builder 2254" && echo hi > "$OUT/big.ts"': { files: [{ word: '$OUT/big.ts' }], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: '~/.claude/hooks/lib/issue-spool.sh', path: `${'/Users'}/dan/.claude/hooks/lib/issue-spool.sh`, args: [{ word: 'note', path: '/w/app/note' }, { word: '.', path: '/w/app' }, { word: 'reads $PWD and every *.ts file, so why?' }, { word: 'builder 2254', path: '/w/app/builder 2254' }] }], stdout: [{ word: '$OUT/big.ts' }] },
  'bash payload/hooks/lib/issue-spool.sh note . "reads $PWD and every *.ts file, so why?" "builder 2254"': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: 'payload/hooks/lib/issue-spool.sh', path: '/w/app/payload/hooks/lib/issue-spool.sh', args: [{ word: 'note', path: '/w/app/note' }, { word: '.', path: '/w/app' }, { word: 'reads $PWD and every *.ts file, so why?' }, { word: 'builder 2254', path: '/w/app/builder 2254' }] }] },
  'bash ~/.claude/hooks/lib/issue-spool.sh append . "$RECORD"': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: '~/.claude/hooks/lib/issue-spool.sh', path: `${'/Users'}/dan/.claude/hooks/lib/issue-spool.sh`, args: [{ word: 'append', path: '/w/app/append' }, { word: '.', path: '/w/app' }, { word: '$RECORD' }] }] },
  // #2636: the end of turn review's clear line, handed the project folder whose spool key it reads.
  [`bash ~/.claude/hooks/lib/issue-spool.sh clear /w/app ${'/Users'}/dan/.claude/projects/app/s1.jsonl /tmp/review.s1.manifest`]: { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: '~/.claude/hooks/lib/issue-spool.sh', path: `${'/Users'}/dan/.claude/hooks/lib/issue-spool.sh`, args: [{ word: 'clear', path: '/w/app/clear' }, { word: '/w/app', path: '/w/app' }, { word: `${'/Users'}/dan/.claude/projects/app/s1.jsonl`, path: `${'/Users'}/dan/.claude/projects/app/s1.jsonl` }, { word: '/tmp/review.s1.manifest', path: '/tmp/review.s1.manifest' }] }] },
  [`bash ~/.claude/hooks/lib/issue-spool.sh clear /w/app ${'/Users'}/dan/.claude/projects/app/s1.jsonl /tmp/review.s1.manifest && sed -i '' 's/a/b/' src/big.ts`]: { files: [{ word: 'src/big.ts', path: '/w/app/src/big.ts', edits: true }], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: '~/.claude/hooks/lib/issue-spool.sh', path: `${'/Users'}/dan/.claude/hooks/lib/issue-spool.sh`, args: [{ word: 'clear', path: '/w/app/clear' }, { word: '/w/app', path: '/w/app' }, { word: `${'/Users'}/dan/.claude/projects/app/s1.jsonl`, path: `${'/Users'}/dan/.claude/projects/app/s1.jsonl` }, { word: '/tmp/review.s1.manifest', path: '/tmp/review.s1.manifest' }] }] },
  'bash ~/.claude/hooks/lib/issue-spool.sh sweep-stamps src/ review.': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: '~/.claude/hooks/lib/issue-spool.sh', path: `${'/Users'}/dan/.claude/hooks/lib/issue-spool.sh`, args: [{ word: 'sweep-stamps', path: '/w/app/sweep-stamps' }, { word: 'src/', path: '/w/app/src' }, { word: 'review.', path: '/w/app/review.' }] }] },
  'bash payload/hooks/lib/issue-spool.sh clear /w/app': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: 'payload/hooks/lib/issue-spool.sh', path: '/w/app/payload/hooks/lib/issue-spool.sh', args: [{ word: 'clear', path: '/w/app/clear' }, { word: '/w/app', path: '/w/app' }] }] },
  // #2246: a write whose unreadable word, and so the question about it, is longer than the store's 256 characters.
  [`echo hi > "$OUT/${'a'.repeat(300)}.ts"`]: { files: [{ word: `$OUT/${'a'.repeat(300)}.ts` }], changes: [], unnamed: [], stdout: [{ word: `$OUT/${'a'.repeat(300)}.ts` }] },
  "sed -i '' 's/a/b/' src/lib/slack.ts": { files: [{ word: 'src/lib/slack.ts', path: '/w/app/src/lib/slack.ts', edits: true }], changes: [], unnamed: [] },
  'echo hi > "$OUT/big.ts"': { files: [{ word: '$OUT/big.ts' }], changes: [], unnamed: [], stdout: [{ word: '$OUT/big.ts' }] },
  'echo hi > "$OUT/other.ts"': { files: [{ word: '$OUT/other.ts' }], changes: [], unnamed: [], stdout: [{ word: '$OUT/other.ts' }] },
  'npm test': {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a program the write reader does not know","script":"npm","tool":true,"unknown":true,"why":"npm is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs","remedy":"To only read a file, use a program the mods know only reads (cat, grep, head, tail, wc, diff and the others listed under \"The programs that only read\" in claude-config's docs/mods-design.md). If npm only reads too, ask Dan to add it to that list: only he may.","args":[{"word":"test","path":"/w/app/test"}]}]},
  'grep -n x src/big.ts > /tmp/out.txt': { files: [{ word: '/tmp/out.txt', path: '/tmp/out.txt' }], changes: [], unnamed: [], stdout: [{ word: '/tmp/out.txt', path: '/tmp/out.txt' }] },
  'echo x > src/new.ts': { files: [{ word: 'src/new.ts', path: '/w/app/src/new.ts' }], changes: [], unnamed: [], stdout: [{ word: 'src/new.ts', path: '/w/app/src/new.ts' }] },
  'echo x > "$OUT/log.txt"': { files: [{ word: '$OUT/log.txt' }], changes: [], unnamed: [], stdout: [{ word: '$OUT/log.txt' }] },
  'rm src/big.ts': { files: [], changes: [{ word: 'src/big.ts', path: '/w/app/src/big.ts', does: 'remove' }], unnamed: [] },
  "perl -pi -e 's/a/b/' /tmp/x/*.ts": { files: [{ word: '/tmp/x/*.ts', folder: '/tmp/x', edits: true }], changes: [], unnamed: [] },
  // Two commands whose 32 bit hash is the same (#2142 lessons review), and a write reaching a whole folder.
  'echo hi > "$OUT/a132789.ts"': { files: [{ word: '$OUT/a132789.ts' }], changes: [], unnamed: [], stdout: [{ word: '$OUT/a132789.ts' }] },
  'echo hi > "$OUT/a729192.ts"': { files: [{ word: '$OUT/a729192.ts' }], changes: [], unnamed: [], stdout: [{ word: '$OUT/a729192.ts' }] },
  "find src -name '*.ts' -exec sed -i '' 's/a/b/' {} +": { files: [{ word: 'src', path: '/w/app/src', edits: true, tree: true }], changes: [], unnamed: [] },
  "find docs -exec sed -i '' 's/a/b/' {} +": { files: [{ word: 'docs', path: '/w/app/docs', edits: true, tree: true }], changes: [], unnamed: [] },
  // #2373: a write reaching a whole folder holding more files that could be held than are judged one by one.
  "find gen -exec sed -i '' 's/a/b/' {} +": { files: [{ word: 'gen', path: '/w/app/gen', edits: true, tree: true }], changes: [], unnamed: [] },
  // #2321: a folder handed to a script, or a copy's folder destination, named by its path alone.
  'python3 rewrite.py src/': { files: [], changes: [], unnamed: [], runs: [{ what: 'a python3 script file', script: 'rewrite.py', path: '/w/app/rewrite.py', args: [{ word: 'src/', path: '/w/app/src' }] }] },
  'python3 rewrite.py docs': { files: [], changes: [], unnamed: [], runs: [{ what: 'a python3 script file', script: 'rewrite.py', path: '/w/app/rewrite.py', args: [{ word: 'docs', path: '/w/app/docs' }] }] },
  'python3 rewrite.py gen': { files: [], changes: [], unnamed: [], runs: [{ what: 'a python3 script file', script: 'rewrite.py', path: '/w/app/rewrite.py', args: [{ word: 'gen', path: '/w/app/gen' }] }] },
  'python3 rewrite.py src/locked': { files: [], changes: [], unnamed: [], runs: [{ what: 'a python3 script file', script: 'rewrite.py', path: '/w/app/rewrite.py', args: [{ word: 'src/locked', path: '/w/app/src/locked' }] }] },
  // A cp source ending in slash dot copies what lib holds into src, a whole tree (#2396).
  'cp -R lib/. src/': { files: [{ word: 'src/.', path: '/w/app/src/.', sources: ['/w/app/lib'] }, { word: 'src', path: '/w/app/src', sources: ['/w/app/lib'], tree: true }], changes: [], unnamed: [] },
  // ditto merges what a source folder holds into its destination whatever the slash, a tree (#2396).
  'ditto gen/ src/': { files: [{ word: 'src/gen', path: '/w/app/src/gen', sources: ['/w/app/gen'] }, { word: 'src', path: '/w/app/src', sources: ['/w/app/gen'], tree: true }], changes: [], unnamed: [] },
  // rsync copies what a source ending in a slash holds into src, a whole tree (#2396).
  'rsync -a lib/ src/': { files: [{ word: 'src/', path: '/w/app/src', sources: ['/w/app/lib'], mayBeFolder: true, tree: true }], changes: [], unnamed: [] },
  // #2320: a double quoted regex ending in a dollar sign the shell leaves as text, and three words a script is handed that the shell expands.
  'python3 probe.py "^foo.*bar$"': { files: [], changes: [], unnamed: [], runs: [{ what: 'a python3 script file', script: 'probe.py', path: '/w/app/probe.py', args: [{ word: '^foo.*bar$', unexpanded: true }] }] },
  'python3 probe.py "$OUT/big.ts"': { files: [], changes: [], unnamed: [], runs: [{ what: 'a python3 script file', script: 'probe.py', path: '/w/app/probe.py', args: [{ word: '$OUT/big.ts' }] }] },
  "python3 probe.py x$'y'": { files: [], changes: [], unnamed: [], runs: [{ what: 'a python3 script file', script: 'probe.py', path: '/w/app/probe.py', args: [{ word: 'x$y' }] }] },
  // Since #3491 a command the text ends in inside a quote that never closes is given as unread too.
  'python3 probe.py "$(': {
    files: [],
    changes: [],
    unnamed: [],
    runs: [{ what: 'a python3 script file', script: 'probe.py', path: '/w/app/probe.py', args: [{ word: '$(' }] }],
    unread: [{ words: ['python3', 'probe.py', '$('], why: 'holding a quote that never closes, so what the shell runs from there on cannot be read', folder: '/w/app' }],
  },
  // #2402: a word whose every dollar sign the shell leaves as text names the file it spells.
  'python3 probe.py "src/big$.ts"': { files: [], changes: [], unnamed: [], runs: [{ what: 'a python3 script file', script: 'probe.py', path: '/w/app/probe.py', args: [{ word: 'src/big$.ts', path: '/w/app/src/big$.ts', unexpanded: true }] }] },
  'python3 probe.py "src/big.ts$"': { files: [], changes: [], unnamed: [], runs: [{ what: 'a python3 script file', script: 'probe.py', path: '/w/app/probe.py', args: [{ word: 'src/big.ts$', path: '/w/app/src/big.ts$', unexpanded: true }] }] },
  // #2407: a folder handed to a script whose own text is read for what it writes there.
  'bash scan.sh src/': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: 'scan.sh', path: '/w/app/scan.sh', args: [{ word: 'src/', path: '/w/app/src' }] }] },
  './scan.sh src/': { files: [], changes: [], unnamed: [], runs: [{ what: 'a script file run directly', script: './scan.sh', path: '/w/app/scan.sh', args: [{ word: 'src/', path: '/w/app/src' }] }] },
  'bash rewrite.sh src/': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: 'rewrite.sh', path: '/w/app/rewrite.sh', args: [{ word: 'src/', path: '/w/app/src' }] }] },
  'bash wrap.sh src/': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: 'wrap.sh', path: '/w/app/wrap.sh', args: [{ word: 'src/', path: '/w/app/src' }] }] },
  'bash locked.sh src/': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: 'locked.sh', path: '/w/app/locked.sh', args: [{ word: 'src/', path: '/w/app/src' }] }] },
  'python3 rewrite.py srclink': { files: [], changes: [], unnamed: [], runs: [{ what: 'a python3 script file', script: 'rewrite.py', path: '/w/app/rewrite.py', args: [{ word: 'srclink', path: '/w/app/srclink' }] }] },
  './odd.sh src/': { files: [], changes: [], unnamed: [], runs: [{ what: 'a script file run directly', script: './odd.sh', path: '/w/app/odd.sh', args: [{ word: 'src/', path: '/w/app/src' }] }] },
  // #2426 lessons review: one folder handed to two scripts, the one that writes first or second.
  'bash scan.sh src/ && python3 rewrite.py src/': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: 'scan.sh', path: '/w/app/scan.sh', args: [{ word: 'src/', path: '/w/app/src' }] }, { what: 'a python3 script file', script: 'rewrite.py', path: '/w/app/rewrite.py', args: [{ word: 'src/', path: '/w/app/src' }] }] },
  'python3 rewrite.py src/ && bash scan.sh src/': { files: [], changes: [], unnamed: [], runs: [{ what: 'a python3 script file', script: 'rewrite.py', path: '/w/app/rewrite.py', args: [{ word: 'src/', path: '/w/app/src' }] }, { what: 'a bash script file', script: 'scan.sh', path: '/w/app/scan.sh', args: [{ word: 'src/', path: '/w/app/src' }] }] },
  'bash scan.sh src/ && bash rewrite.sh src/': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: 'scan.sh', path: '/w/app/scan.sh', args: [{ word: 'src/', path: '/w/app/src' }] }, { what: 'a bash script file', script: 'rewrite.sh', path: '/w/app/rewrite.sh', args: [{ word: 'src/', path: '/w/app/src' }] }] },
  'bash rewrite.sh src/ && bash scan.sh src/': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: 'rewrite.sh', path: '/w/app/rewrite.sh', args: [{ word: 'src/', path: '/w/app/src' }] }, { what: 'a bash script file', script: 'scan.sh', path: '/w/app/scan.sh', args: [{ word: 'src/', path: '/w/app/src' }] }] },
  'bash scan.sh src/ && bash scan.sh ./src': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: 'scan.sh', path: '/w/app/scan.sh', args: [{ word: 'src/', path: '/w/app/src' }] }, { what: 'a bash script file', script: 'scan.sh', path: '/w/app/scan.sh', args: [{ word: './src', path: '/w/app/src' }] }] },
  // #2920: a node script handed a module to load and a folder to read, its output redirected.
  'node measure.mjs lib/rules.ts src/ > /tmp/notes/out.txt': { files: [{ word: '/tmp/notes/out.txt', path: '/tmp/notes/out.txt' }], changes: [], unnamed: [], runs: [{ what: 'a node script file', script: 'measure.mjs', path: '/w/app/measure.mjs', args: [{ word: 'lib/rules.ts', path: '/w/app/lib/rules.ts' }, { word: 'src/', path: '/w/app/src' }] }], stdout: [{ word: '/tmp/notes/out.txt', path: '/tmp/notes/out.txt' }] },
  // #2527: a check like tools/check-mods.sh handed a folder, held by Dan's decision, and a loop handing
  // a script quoted search terms, plain words, and words it cannot read.
  'bash check.sh src/': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: 'check.sh', path: '/w/app/check.sh', args: [{ word: 'src/', path: '/w/app/src' }] }] },
  "for t in \"*push*\" 'gate'; do bash check.sh --like \"$t\"; done": { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: 'check.sh', path: '/w/app/check.sh', args: [{ word: '*push*', folder: '/w/app', quoted: true }, { word: '$t', path: '/w/app/gate' }] }] },
  // A shell in a loop over plain words is read once for each word, so each is a run of its own (#4329).
  'for t in "a" "b"; do bash check.sh --like "$t"; done': {
    files: [],
    changes: [],
    unnamed: [],
    runs: [
      { what: 'a bash script file', script: 'check.sh', path: '/w/app/check.sh', args: [{ word: 'a', path: '/w/app/a' }] },
      { what: 'a bash script file', script: 'check.sh', path: '/w/app/check.sh', args: [{ word: 'b', path: '/w/app/b' }] },
    ],
  },
  'for t in $(cat list); do bash check.sh "$t"; done': { files: [], changes: [], unnamed: [], runs: [{ what: 'a bash script file', script: 'check.sh', path: '/w/app/check.sh', args: [{ word: '$t' }] }] },
  // #2823: a test runner handed folders, the same with an update flag or an output option, and a runner
  // beside a redirect, tee, cp, sed -i or a python heredoc. Since #4332 each run is handed every word
  // (`args`), and carries what its flags alone say it changes (`tests`), which the area check judges.
  "npx vitest run src/ src/lib src/big.test.ts | grep -v \"^ok\" | tail -20": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a tool run through npx","script":"vitest","tool":true,"args":[{"word":"run","path":"/w/app/run"},{"word":"src/","path":"/w/app/src"},{"word":"src/lib","path":"/w/app/src/lib"},{"word":"src/big.test.ts","path":"/w/app/src/big.test.ts"}],"tests":[]}]},
  "npx jest src/ src/lib": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a tool run through npx","script":"jest","tool":true,"args":[{"word":"src/","path":"/w/app/src"},{"word":"src/lib","path":"/w/app/src/lib"}],"tests":[]}]},
  "python3 -m pytest src/ src/lib -q": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a python3 module run with -m","script":"pytest","tool":true,"args":[{"word":"src/","path":"/w/app/src"},{"word":"src/lib","path":"/w/app/src/lib"}],"tests":[]}]},
  "python3 -m unittest src/big_test.py src/lib": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a python3 module run with -m","script":"unittest","tool":true,"args":[{"word":"src/big_test.py","path":"/w/app/src/big_test.py"},{"word":"src/lib","path":"/w/app/src/lib"}],"tests":[]}]},
  "bun test src/ src/lib": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"the test runner bun test","script":"bun test","tool":true,"args":[{"word":"src/","path":"/w/app/src"},{"word":"src/lib","path":"/w/app/src/lib"}],"tests":[]}]},
  "node --test src/ src/lib": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"the test runner node --test","script":"node --test","tool":true,"args":[{"word":"src/","path":"/w/app/src"},{"word":"src/lib","path":"/w/app/src/lib"}],"tests":[]}]},
  "npx vitest run -u src/": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a tool run through npx","script":"vitest","tool":true,"args":[{"word":"run","path":"/w/app/run"},{"word":"src/","path":"/w/app/src"}],"tests":[{"word":"run","path":"/w/app/run"},{"word":"src/","path":"/w/app/src"}]}]},
  "npx vitest run --update src/": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a tool run through npx","script":"vitest","tool":true,"args":[{"word":"run","path":"/w/app/run"},{"word":"src/","path":"/w/app/src"}],"tests":[{"word":"run","path":"/w/app/run"},{"word":"src/","path":"/w/app/src"}]}]},
  "npx jest --updateSnapshot src/": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a tool run through npx","script":"jest","tool":true,"args":[{"word":"src/","path":"/w/app/src"}],"tests":[{"word":"src/","path":"/w/app/src"}]}]},
  "python3 -m pytest --snapshot-update src/": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a python3 module run with -m","script":"pytest","tool":true,"args":[{"word":"src/","path":"/w/app/src"}],"tests":[{"word":"src/","path":"/w/app/src"}]}]},
  "bun test --update-snapshots src/": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"the test runner bun test","script":"bun test","tool":true,"args":[{"word":"src/","path":"/w/app/src"}],"tests":[{"word":"src/","path":"/w/app/src"}]}]},
  "npx vitest run src/ --outputFile=src/big.ts": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a tool run through npx","script":"vitest","tool":true,"args":[{"word":"run","path":"/w/app/run"},{"word":"src/","path":"/w/app/src"},{"word":"src/big.ts","path":"/w/app/src/big.ts"}],"tests":[{"word":"src/big.ts","path":"/w/app/src/big.ts"}]}]},
  "npx vitest run src/ --outputFile.junit src/big.ts": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a tool run through npx","script":"vitest","tool":true,"args":[{"word":"run","path":"/w/app/run"},{"word":"src/","path":"/w/app/src"},{"word":"src/big.ts","path":"/w/app/src/big.ts"}],"tests":[{"word":"src/big.ts","path":"/w/app/src/big.ts"}]}]},
  "npx vitest run --outputFile.junit=src/big.ts src/lib": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a tool run through npx","script":"vitest","tool":true,"args":[{"word":"run","path":"/w/app/run"},{"word":"src/big.ts","path":"/w/app/src/big.ts"},{"word":"src/lib","path":"/w/app/src/lib"}],"tests":[{"word":"src/big.ts","path":"/w/app/src/big.ts"}]}]},
  "node --test --test-reporter-destination=src/big.ts src/": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"the test runner node --test","script":"node --test","tool":true,"args":[{"word":"src/big.ts","path":"/w/app/src/big.ts"},{"word":"src/","path":"/w/app/src"}],"tests":[{"word":"src/big.ts","path":"/w/app/src/big.ts"}]}]},
  "npx vitest run src/ > src/big.ts": {"files":[{"word":"src/big.ts","path":"/w/app/src/big.ts"}],"changes":[],"unnamed":[],"runs":[{"what":"a tool run through npx","script":"vitest","tool":true,"args":[{"word":"run","path":"/w/app/run"},{"word":"src/","path":"/w/app/src"}],"tests":[]}],"stdout":[{"word":"src/big.ts","path":"/w/app/src/big.ts"}]},
  "python3 -m pytest src/ 2>&1 | tee src/big.ts": {"files":[{"word":"src/big.ts","path":"/w/app/src/big.ts"}],"changes":[],"unnamed":[],"runs":[{"what":"a python3 module run with -m","script":"pytest","tool":true,"args":[{"word":"src/","path":"/w/app/src"}],"tests":[]}]},
  "node --test src/ src/lib >> src/big.ts": {"files":[{"word":"src/big.ts","path":"/w/app/src/big.ts"}],"changes":[],"unnamed":[],"runs":[{"what":"the test runner node --test","script":"node --test","tool":true,"args":[{"word":"src/","path":"/w/app/src"},{"word":"src/lib","path":"/w/app/src/lib"}],"tests":[]}],"stdout":[{"word":"src/big.ts","path":"/w/app/src/big.ts"}]},
  "npx vitest run src/ && cp /tmp/big.ts src/big.ts": {"files":[{"word":"src/big.ts","path":"/w/app/src/big.ts","sources":["/tmp/big.ts"],"mayBeFolder":true}],"changes":[],"unnamed":[],"runs":[{"what":"a tool run through npx","script":"vitest","tool":true,"args":[{"word":"run","path":"/w/app/run"},{"word":"src/","path":"/w/app/src"}],"tests":[]}]},
  "npx vitest run src/ && sed -i '' 's/a/b/' src/big.ts": {"files":[{"word":"src/big.ts","path":"/w/app/src/big.ts","edits":true}],"changes":[],"unnamed":[],"runs":[{"what":"a tool run through npx","script":"vitest","tool":true,"args":[{"word":"run","path":"/w/app/run"},{"word":"src/","path":"/w/app/src"}],"tests":[]}]},
  "npx vitest run src/ && python3 - <<'EOF'\nopen('src/big.ts', 'w').write('x')\nEOF": {"files":[],"changes":[],"unnamed":[{"what":"a python3 script on standard input","words":["python3","-","<<EOF"],"inputs":[],"targets":["/w/app/src/big.ts"],"program":"open('src/big.ts', 'w').write('x')","folder":"/w/app"}],"runs":[{"what":"a tool run through npx","script":"vitest","tool":true,"args":[{"word":"run","path":"/w/app/run"},{"word":"src/","path":"/w/app/src"}],"tests":[]}]},
  // #4332: a module or tool that is no test runner, handed a held file, is judged by every word.
  "python3 -m mytool src/big.ts": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a python3 module run with -m","script":"mytool","tool":true,"args":[{"word":"src/big.ts","path":"/w/app/src/big.ts"}]}]},
  "npx tsx gen.ts src/big.ts": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a tool run through npx","script":"tsx","tool":true,"args":[{"word":"gen.ts","path":"/w/app/gen.ts"},{"word":"src/big.ts","path":"/w/app/src/big.ts"}]}]},
  // #3323: a program the reader does not know handed a held file, a folder or words that are no file; a form of a
  // listed one that runs a program; the listed ones reading the same file; an unpack into a folder, one naming a
  // member, and a listing. Measured from the reader on 2026-11-21.
  "prettier --write src/big.ts": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a program the write reader does not know","script":"prettier","tool":true,"unknown":true,"why":"prettier is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs","remedy":"To only read a file, use a program the mods know only reads (cat, grep, head, tail, wc, diff and the others listed under \"The programs that only read\" in claude-config's docs/mods-design.md). If prettier only reads too, ask Dan to add it to that list: only he may.","args":[{"word":"src/big.ts","path":"/w/app/src/big.ts"}]}]},
  "mystery src/": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a program the write reader does not know","script":"mystery","tool":true,"unknown":true,"why":"mystery is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs","remedy":"To only read a file, use a program the mods know only reads (cat, grep, head, tail, wc, diff and the others listed under \"The programs that only read\" in claude-config's docs/mods-design.md). If mystery only reads too, ask Dan to add it to that list: only he may.","args":[{"word":"src/","path":"/w/app/src"}]}]},
  "[[ -f src/big.ts ]]": {"files":[],"changes":[],"unnamed":[]},
  "rg --pre ./tool x src/big.ts": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"rg with --pre, which runs a program on each file","script":"rg","tool":true,"unknown":true,"why":"rg with --pre runs a program on each file","remedy":"Without --pre, rg only reads.","args":[{"word":"./tool","path":"/w/app/tool"},{"word":"x","path":"/w/app/x"},{"word":"src/big.ts","path":"/w/app/src/big.ts"}]}]},
  "cat src/big.ts": {"files":[],"changes":[],"unnamed":[]},
  "grep -n x src/big.ts": {"files":[],"changes":[],"unnamed":[]},
  "wc -l src/big.ts": {"files":[],"changes":[],"unnamed":[]},
  "[ -f src/big.ts ]": {"files":[],"changes":[],"unnamed":[]},
  "gh pr view 5": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a program the write reader does not know","script":"gh","tool":true,"unknown":true,"why":"gh is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs","remedy":"To only read a file, use a program the mods know only reads (cat, grep, head, tail, wc, diff and the others listed under \"The programs that only read\" in claude-config's docs/mods-design.md). If gh only reads too, ask Dan to add it to that list: only he may.","args":[{"word":"pr","path":"/w/app/pr"},{"word":"view","path":"/w/app/view"},{"word":"5","path":"/w/app/5"}]}]},
  "sleep 2": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a program the write reader does not know","script":"sleep","tool":true,"unknown":true,"why":"sleep is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs","remedy":"To only read a file, use a program the mods know only reads (cat, grep, head, tail, wc, diff and the others listed under \"The programs that only read\" in claude-config's docs/mods-design.md). If sleep only reads too, ask Dan to add it to that list: only he may.","args":[{"word":"2","path":"/w/app/2"}]}]},
  "mystery notes.md": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a program the write reader does not know","script":"mystery","tool":true,"unknown":true,"why":"mystery is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs","remedy":"To only read a file, use a program the mods know only reads (cat, grep, head, tail, wc, diff and the others listed under \"The programs that only read\" in claude-config's docs/mods-design.md). If mystery only reads too, ask Dan to add it to that list: only he may.","args":[{"word":"notes.md","path":"/w/app/notes.md"}]}]},
  "tar -xzf /tmp/a.tgz -C src": {"files":[],"changes":[],"unnamed":[{"what":"an archive tar unpacks","words":["tar","-xzf","/tmp/a.tgz","-C","src"],"inputs":[],"into":"/w/app/src","folder":"/w/app/src"}]},
  "tar -xzf /tmp/a.tgz src/big.ts": {"files":[{"word":"src/big.ts","path":"/w/app/src/big.ts"}],"changes":[],"unnamed":[{"what":"an archive tar unpacks","words":["tar","-xzf","/tmp/a.tgz","src/big.ts"],"inputs":[],"into":"/w/app","folder":"/w/app"}]},
  "tar -tzf /tmp/a.tgz": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a program the write reader does not know","script":"tar","tool":true,"unknown":true,"why":"tar is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs","remedy":"To only read a file, use a program the mods know only reads (cat, grep, head, tail, wc, diff and the others listed under \"The programs that only read\" in claude-config's docs/mods-design.md). If tar only reads too, ask Dan to add it to that list: only he may.","args":[{"word":"/tmp/a.tgz","path":"/tmp/a.tgz"}]}]},
  // #3323, the area check left out: commands whose program the reader marks unknown, in a checkout where what they are
  // handed could be held, and a write beside one. Measured from the reader on 2026-11-21.
  "gh pr view 5 --json state": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a program the write reader does not know","script":"gh","tool":true,"unknown":true,"why":"gh is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs","remedy":"To only read a file, use a program the mods know only reads (cat, grep, head, tail, wc, diff and the others listed under \"The programs that only read\" in claude-config's docs/mods-design.md). If gh only reads too, ask Dan to add it to that list: only he may.","args":[{"word":"pr","path":"/w/app/pr"},{"word":"view","path":"/w/app/view"},{"word":"5","path":"/w/app/5"},{"word":"state","path":"/w/app/state"}]}]},
  "claude plugin test src": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a program the write reader does not know","script":"claude","tool":true,"unknown":true,"why":"claude is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs","remedy":"To only read a file, use a program the mods know only reads (cat, grep, head, tail, wc, diff and the others listed under \"The programs that only read\" in claude-config's docs/mods-design.md). If claude only reads too, ask Dan to add it to that list: only he may.","args":[{"word":"plugin","path":"/w/app/plugin"},{"word":"test","path":"/w/app/test"},{"word":"src","path":"/w/app/src"}]}]},
  "swiftc -o out App/Main.swift": {"files":[],"changes":[],"unnamed":[],"runs":[{"what":"a program the write reader does not know","script":"swiftc","tool":true,"unknown":true,"why":"swiftc is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs","remedy":"To only read a file, use a program the mods know only reads (cat, grep, head, tail, wc, diff and the others listed under \"The programs that only read\" in claude-config's docs/mods-design.md). If swiftc only reads too, ask Dan to add it to that list: only he may.","args":[{"word":"out","path":"/w/app/out"},{"word":"App/Main.swift","path":"/w/app/App/Main.swift"}]}]},
  "prettier --write src/big.ts && sed -i '' 's/a/b/' src/lib/slack.ts": {"files":[{"word":"src/lib/slack.ts","path":"/w/app/src/lib/slack.ts","edits":true}],"changes":[],"unnamed":[],"runs":[{"what":"a program the write reader does not know","script":"prettier","tool":true,"unknown":true,"why":"prettier is a program the mods do not know, so what it does with a file it is handed cannot be read before it runs","remedy":"To only read a file, use a program the mods know only reads (cat, grep, head, tail, wc, diff and the others listed under \"The programs that only read\" in claude-config's docs/mods-design.md). If prettier only reads too, ask Dan to add it to that list: only he may.","args":[{"word":"src/big.ts","path":"/w/app/src/big.ts"}]}]},
  "truncate -s 0 src/big.ts": {"files":[],"changes":[{"word":"src/big.ts","path":"/w/app/src/big.ts","does":"truncate"}],"unnamed":[]},
}

// The area check in a session (#1506): the first edit a session makes to each existing source or
// test file is held when an open structural issue names the file or the file is growing fast (#1509),
// and the session decides, through the decide tool, before it is let through. Phase 1 (#1508) only
// logged what it would have done; that log, outside ~/.claude, is kept, with the hold's decisions.

test("the world's copy of mod-kit's shell reader answers every measured command as WRITES records it (#2142)", async () => {
  for (const [command, measured] of Object.entries(WRITES)) expect([command, JSON.parse(JSON.stringify(commandWrites(command, APP, HOME)))]).toEqual([command, measured])
})

test('a session start writes a loaded record outside ~/.claude, so a week with none reads as no load, never as no firings (L90)', KIT, async ($, on) => {
  const w = world($, on)
  await $.session.start({ cwd: APP, surface: 'terminal', isInteractive: true } as never)
  await w.clock.settle()
  const loaded = w.records().filter(r => r.kind === 'loaded')
  expect(loaded.length).toBe(1)
  expect(loaded[0]).toMatchObject({ v: 1, kind: 'loaded', session: 's1', rule: 2 })
})

test("a session start warms the session's repository, so its first edit within the hour reads no list of its own", KIT, async ($, on) => {
  const w = world($, on)
  await $.session.start({ cwd: APP, surface: 'terminal', isInteractive: true } as never)
  await w.clock.settle()
  expect(ghLists(w)).toBe(1)
  await edit($ as never, w, `${APP}/src/lib/slack.ts`)
  expect(ghLists(w)).toBe(1)
  expect(w.judged()[0]?.issues).toMatchObject({ state: 'read', count: 2 })
})


test('the first edit to a file a structural issue names is held: refused with the facts and how to decide, a card drawn, nothing run, logged as held', KIT, async ($, on) => {
  const w = world($, on)
  const r = await edit($ as never, w, SLACK)
  const why = refusal(r)
  expect(why).toContain('The area check held this Edit to src/lib/slack.ts.')
  expect(why).toContain('#41 (p2, tech-debt)')
  expect(why).toContain(`${DECIDE_TOOL} with {"call": "c1", "decision": "proceed"`)
  expect(w.passed).toEqual([])
  expect(w.cards).toEqual([expect.objectContaining({ toolUseId: 'c1', guard: 'Area check' })])
  expect(String(w.cards[0]?.reason)).toContain('#41')
  const [j] = w.judged()
  expect(j).toMatchObject({
    v: 2, kind: 'judged', session: 's1', agent: null, repo: 'dan/app', path: 'src/lib/slack.ts', fileKind: 'source',
    branch: '12-feature', mergeBase: 'mb123', head: SHA, decision: 'held', why: ['issues'], shown: [41], excluded: [], own: [12],
    matches: [{ n: 41, how: 'path', structural: ['tech-debt'], priority: 'p2' }],
    growth: { net: 8, size: null, fixes: 0, rank: null, crosses: false },
  })
  expect(typeof j?.ms).toBe('number')
})

test('a held edit is not claimed, so sending it again before deciding is held again', KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, SLACK)
  const again = await edit($ as never, w, SLACK, {}, 'c2')
  expect(refusal(again)).toContain('"call": "c2"')
  expect(w.judged().map(j => j.decision)).toEqual(['held', 'held'])
  expect(w.passed).toEqual([])
})

test('deciding proceed with a reason claims the file: the edit sent again goes through, untouched, and is not judged again', KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, SLACK)
  const d = await decide($ as never, { call: 'c1', decision: 'proceed', reason: REASON })
  expect(d.deny).toBe(undefined)
  expect(said(d)).toContain('Send the Edit to src/lib/slack.ts again')
  const r = await edit($ as never, w, SLACK, {}, 'c2')
  expect(r.result).toBe('done')
  expect(w.passed).toEqual([`Edit ${SLACK}`])
  expect(w.judged().length).toBe(1)
  // Version 3 (#1510): the branch and merge base the pull request line is matched by.
  expect(w.records().find(x => x.kind === 'decided')).toMatchObject({ v: 3, session: 's1', agent: null, repo: 'dan/app', branch: '12-feature', mergeBase: 'mb123', path: 'src/lib/slack.ts', call: 'c1', decision: 'proceed', reason: REASON })
})

test('a proceed reason that says nothing is refused, and the edit stays held', KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, SLACK)
  expect(refusal(await decide($ as never, { call: 'c1', decision: 'proceed', reason: 'n/a' }))).toContain('is a placeholder, not a reason')
  expect(refusal(await decide($ as never, { call: 'c1', decision: 'proceed' }))).toContain('No reason was given')
  expect(refusal(await decide($ as never, { call: 'c1', decision: 'maybe' }))).toContain('is not a decision')
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c2'))).toContain('The area check held this Edit')
  expect(w.records().filter(x => x.kind === 'decided')).toEqual([])
})

test('a decision names a held call, and only the session or agent it was held for can take it, so no file is cleared ahead', KIT, async ($, on) => {
  const w = world($, on)
  expect(refusal(await decide($ as never, { call: 'zz', decision: 'proceed', reason: REASON }))).toContain('No edit of yours is held under zz')
  await edit($ as never, w, SLACK)
  expect(refusal(await decide($ as never, { call: 'c1', decision: 'proceed', reason: REASON }, { agentId: 'a1' }))).toContain('No edit of yours is held under c1')
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c2'))).toContain('The area check held this Edit')
})

test('fold names one of the issues the hold showed, and a file held for growth alone has none to fold', KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, SLACK)
  expect(refusal(await decide($ as never, { call: 'c1', decision: 'fold', issue: 99 }))).toContain('is not an issue the hold showed')
  const d = await decide($ as never, { call: 'c1', decision: 'fold', issue: 41 })
  expect(said(d)).toContain('#41')
  expect(w.records().find(x => x.kind === 'decided')).toMatchObject({ decision: 'fold', issue: 41, call: 'c1' })
  expect((await edit($ as never, w, SLACK, {}, 'c2')).result).toBe('done')
  await edit($ as never, w, `${APP}/src/big.ts`, {}, 'c3')
  expect(refusal(await decide($ as never, { call: 'c3', decision: 'fold', issue: 41 }))).toContain('held for its growth alone')
})

test('restructure in the main session asks Dan in the dialog, worded by the hook, and Proceed anyway releases the file', KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, SLACK)
  const d = await decide($ as never, { call: 'c1', decision: 'restructure' })
  expect(said(d)).toContain('area-check:c1')
  expect(w.store[QKEY]).toMatchObject({ state: 'pending', issues: [41], session: 's1', call: 'c1', agent: null })
  w.ctl.answer = 'Proceed anyway'
  const q = await askDan($ as never, 'c1')
  expect(w.asked[0]?.question.startsWith('Restructure src/lib/slack.ts before this work?')).toBe(true)
  expect(w.asked[0]?.options.map(o => o.label)).toEqual(['Restructure first', 'Proceed anyway', 'Fold in'])
  expect(said(q)).toContain('Send the Edit to src/lib/slack.ts again')
  expect(w.store[QKEY]).toMatchObject({ state: 'answered', answer: 'Proceed anyway', issues: [41] })
  expect((await edit($ as never, w, SLACK, {}, 'c2')).result).toBe('done')
  expect(w.records().find(x => x.kind === 'decided')).toMatchObject({ decision: 'proceed', by: 'dan', call: 'c1' })
})

test('Restructure first releases the file for the structural fix', KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, SLACK)
  w.ctl.answer = 'Restructure first'
  expect(said(await askDan($ as never, 'c1'))).toContain('Restructure first')
  expect((await edit($ as never, w, SLACK, {}, 'c2')).result).toBe('done')
})

test('Fold in tells Claude to fold with the decide tool, and the edit stays held until it does', KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, SLACK)
  w.ctl.answer = 'Fold in'
  expect(said(await askDan($ as never, 'c1'))).toContain('"decision": "fold"')
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c2'))).toContain('The area check held this Edit')
})

test('an answer Dan did not choose records nothing: the dialog closing while he was away, or an answer typed in', KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, SLACK)
  await decide($ as never, { call: 'c1', decision: 'restructure' })
  w.ctl.answer = 'afk'
  expect(said(await askDan($ as never, 'c1'))).toContain('did not answer')
  w.ctl.answer = 'maybe later'
  expect(said(await askDan($ as never, 'c1'))).toContain('Dan typed "maybe later"')
  expect(w.store[QKEY]).toMatchObject({ state: 'pending' })
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c2'))).toContain('The area check held this Edit')
})

// #3321: Dan decides on the words he reads, so the restructure question is held to the one check of
// text a person approves in a picker (mod-kit's hooks/shown.ts), every field of the call included,
// before he is asked. The refused character is made from its code point, never written here.
test('#3321: a restructure question Dan could not read as written is refused before he is asked, and the file stays held', KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, SLACK)
  await decide($ as never, { call: 'c1', decision: 'restructure' })
  w.ctl.answer = 'Proceed anyway'
  const r = await askDan($ as never, 'c1', { title: `Area${String.fromCodePoint(0x200b)}` })
  expect(refusal(r)).toContain('Field "title" would not reach Dan as written')
  expect(refusal(r)).toContain('is U+200B, a zero width space')
  expect(w.asked.length).toBe(0)
  expect(w.store[QKEY]).toMatchObject({ state: 'pending' })
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c2'))).toContain('The area check held this Edit')
  // Sent without that field, the same question is asked and his answer is recorded.
  expect(said(await askDan($ as never, 'c1'))).toContain('Proceed anyway')
  expect(w.asked.length).toBe(1)
  expect(w.store[QKEY]).toMatchObject({ state: 'answered', answer: 'Proceed anyway' })
})

// #4512: the question is the hook's own, but a fact it carries can hold text set in columns by runs
// of spaces, here the first line of what a failing gh printed. The phone app shows a question in a
// font where spaces line nothing up, so it is asked redrawn, and his answer comes back under the
// question the dialog was handed. Each fact reaches the question as one line, so the redraw here is
// one space for each run; labeled lines from rows are mod-kit's tests/shown.test.ts.
test('#4512: a restructure question holding text set in columns by runs of spaces is asked redrawn, and the answer to the redrawn question is recorded', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.gh = () => ({ exitCode: 1, stdout: '', stderr: `${'HTTP 502'.padEnd(12)}${'Bad Gateway'.padEnd(15)}api.github.com\n` })
  const big = `${APP}/src/big.ts`
  expect(refusal(await edit($ as never, w, big))).toContain('The area check held this Edit')
  await decide($ as never, { call: 'c1', decision: 'restructure' })
  w.ctl.answer = 'Proceed anyway'
  const q = await askDan($ as never, 'c1')
  expect(w.asked.length).toBe(1)
  expect(w.asked[0]?.question).toBe(
    'Restructure src/big.ts before this work? src/big.ts is among the fastest growing large files in dan/app. Its open issues could not be read (HTTP 502 Bad Gateway api.github.com), so its growth alone decided.',
  )
  expect(said(q)).toContain('Dan chose Proceed anyway')
  expect(Object.values(w.store).filter(v => (v as { state?: string }).state === 'answered')).toMatchObject([{ answer: 'Proceed anyway' }])
  expect((await edit($ as never, w, big, {}, 'c2')).result).toBe('done')
})

test('#4512: a held file whose name holds a run of spaces is asked about by that exact name, never closed up', KIT, async ($, on) => {
  const w = world($, on)
  const rel = 'src/my  big.ts'
  w.ctl.tracked = `${TRACKED}\n${rel}`
  w.ctl.numstat = ['\x1efix: stop the crash (#3)', `900\t100\t${rel}`, '\x1eSmall change', '10\t2\tsrc/lib/slack.ts'].join('\n')
  w.ctl.lines = `origin/main:${rel}:2400\n`
  w.files[`${APP}/${rel}`] = 'x'
  expect(refusal(await edit($ as never, w, `${APP}/${rel}`))).toContain('The area check held this Edit')
  await decide($ as never, { call: 'c1', decision: 'restructure' })
  w.ctl.answer = 'Proceed anyway'
  const q = await askDan($ as never, 'c1')
  expect(w.asked.length).toBe(1)
  expect(w.asked[0]?.question.startsWith(`Restructure ${rel} before this work? ${rel} is`)).toBe(true)
  expect(said(q)).toContain('Dan chose Proceed anyway')
})

test('a question no edit is held under, or one a subagent tries to ask, is refused', KIT, async ($, on) => {
  const w = world($, on)
  expect(refusal(await askDan($ as never, 'zz'))).toContain('No edit is held under zz')
  await edit($ as never, w, SLACK)
  expect(refusal(await askDan($ as never, 'c1', { agentId: 'a1' }))).toContain('Only the main session asks Dan')
  expect(w.asked).toEqual([])
})

test("Dan's answer stands for a week for the same issues, so a later first edit applies it without asking", KIT, async ($, on) => {
  const w = world($, on)
  w.store[QKEY] = { state: 'answered', answer: 'Proceed anyway', at: T0 - 1000, issues: [41] }
  expect((await edit($ as never, w, SLACK)).result).toBe('done')
  expect(w.judged()[0]).toMatchObject({ decision: 'held', applied: 'Proceed anyway' })
  expect(w.cards).toEqual([])
})

test("an answer kept under the key questions had before #2246 is no longer read, so the edit is held again (#2256)", KIT, async ($, on) => {
  const w = world($, on)
  w.store[OLD_QKEY] = { state: 'answered', answer: 'Proceed anyway', at: T0 - 1000, issues: [41] }
  expect(refusal(await edit($ as never, w, SLACK))).toContain('The area check held this Edit')
  expect(w.judged()[0]).toMatchObject({ decision: 'held' })
  expect(w.judged()[0]).not.toHaveProperty('applied')
})

test('a question waiting under the key before #2246 is left alone when its held call is decided (#2256)', KIT, async ($, on) => {
  const w = world($, on)
  expect(refusal(await edit($ as never, w, SLACK))).toContain('The area check held this Edit')
  w.store[OLD_QKEY] = { state: 'pending', at: T0, issues: [41], session: 's1', call: 'c1', agent: null }
  await decide($ as never, { call: 'c1', decision: 'proceed', reason: REASON })
  expect(w.store[OLD_QKEY]).toMatchObject({ state: 'pending', call: 'c1' })
})

test("Dan's answer past its week, or for another set of issues, asks again", KIT, async ($, on) => {
  const w = world($, on)
  w.store[QKEY] = { state: 'answered', answer: 'Proceed anyway', at: T0 - ANSWER_MS - 1, issues: [41] }
  expect(refusal(await edit($ as never, w, SLACK))).toContain('The area check held this Edit')
  w.store[QKEY] = { state: 'answered', answer: 'Proceed anyway', at: T0 - 1000, issues: [41, 50] }
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c2'))).toContain('The area check held this Edit')
})

test("a subagent's edit is held for itself, and restructure hands the question to the main session, which is told at the next prompt", KIT, async ($, on) => {
  const w = world($, on)
  const r = await edit($ as never, w, SLACK, { agentId: 'a1' })
  expect(refusal(r)).toContain('hands the question to the main session')
  expect(w.judged()[0]).toMatchObject({ agent: 'a1', decision: 'held' })
  const d = await decide($ as never, { call: 'c1', decision: 'restructure' }, { agentId: 'a1' })
  expect(said(d)).toContain('Stop and report')
  expect(w.store[QKEY]).toMatchObject({ state: 'pending', agent: 'a1', call: 'c1' })
  const p = (await $.prompt.submit({ text: 'go on', origin: { kind: 'composer' }, wait: false } as never)) as R
  expect((p.context ?? []).join(' ')).toContain('src/lib/slack.ts')
  expect((p.context ?? []).join(' ')).toContain('area-check:c1')
  w.ctl.answer = 'Proceed anyway'
  await askDan($ as never, 'c1')
  expect((await edit($ as never, w, SLACK, { agentId: 'a1' }, 'c5')).result).toBe('done')
  const after = (await $.prompt.submit({ text: 'next', origin: { kind: 'composer' }, wait: false } as never)) as R
  expect((after.context ?? []).join(' ')).not.toContain('area-check:c1')
})

test("a subagent's command held once for a folder hands one question to the main session, which is told every file it waits on (#2920)", KIT, async ($, on) => {
  const w = genWorld($, on, 2)
  await bash($ as never, w, 'python3 rewrite.py gen', { agentId: 'a1' })
  const d = await decide($ as never, { call: 'b1', decision: 'restructure' }, { agentId: 'a1' })
  expect(said(d)).toContain('whether to restructure gen/f1.ts and gen/f2.ts first')
  const p = (await $.prompt.submit({ text: 'go on', origin: { kind: 'composer' }, wait: false } as never)) as R
  expect((p.context ?? []).join(' ')).toContain("subagent a1's Bash command, which writes gen/f1.ts and gen/f2.ts, in dan/app, until Dan decides whether to restructure them first")
})

// #2136: the reply to a decision is worded for whoever took it. A subagent deciding its own held edit
// is told to send it again itself; the main session, recording Dan's answer for a subagent's edit, is
// told to pass that on to the agent.
test("a subagent that decides its own held edit is told to send it again itself, not to tell an agent (#2136)", KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, SLACK, { agentId: 'a1' })
  const d = await decide($ as never, { call: 'c1', decision: 'proceed', reason: REASON }, { agentId: 'a1' })
  expect(d.deny).toBe(undefined)
  expect(said(d)).toContain('Send the Edit to src/lib/slack.ts again yourself, unchanged.')
  expect(said(d)).not.toContain('tell that agent')
  expect((await edit($ as never, w, SLACK, { agentId: 'a1' }, 'c2')).result).toBe('done')
})

test("the main session recording Dan's answer for a subagent's held edit is told to have that agent send it again (#2136)", KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, SLACK, { agentId: 'a1' })
  await decide($ as never, { call: 'c1', decision: 'restructure' }, { agentId: 'a1' })
  w.ctl.answer = 'Proceed anyway'
  const a = await askDan($ as never, 'c1')
  expect(said(a)).toContain("The held Edit to src/lib/slack.ts was a subagent's: tell that agent, or a new one, to send it again, unchanged.")
  expect(said(a)).not.toContain('again yourself')
})

test('asleep, restructure notes the question for the morning, one note per issue shown, and asks nobody', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.asleep = true
  await edit($ as never, w, SLACK)
  const d = await decide($ as never, { call: 'c1', decision: 'restructure' })
  expect(said(d)).toContain('asleep')
  expect(w.notes).toEqual([expect.objectContaining({ kind: 'question', repo: 'dan/app', issue: 41 })])
  expect(w.asked).toEqual([])
  expect(w.store[QKEY]).toMatchObject({ state: 'pending' })
})

test('asleep, a note the writer refuses loses no question: it is said, and Dan is asked the way he is when no note was written (#4734)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.asleep = true
  w.ctl.noteFails = true
  await edit($ as never, w, SLACK)
  const d = await decide($ as never, { call: 'c1', decision: 'restructure' })
  expect(said(d)).toContain('Ask Dan now')
  expect(w.logs.join('\n')).toContain('could not note the question whether to restructure src/lib/slack.ts first')
  expect(w.logs.join('\n')).toContain('sleep_note: not written')
  expect(w.store[QKEY]).toMatchObject({ state: 'pending' })
})

test('away, restructure is held by scope modes for when Dan is back', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.away = true
  await edit($ as never, w, SLACK)
  const d = await decide($ as never, { call: 'c1', decision: 'restructure' })
  expect(refusal(d)).toContain('Held: Dan is away')
  expect(String(w.holds[0]?.label)).toContain('src/lib/slack.ts')
  expect(w.asked).toEqual([])
})

test('an edit a settings hook refuses beneath is refused in its words, and never held, judged or claimed', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.refuse = true
  expect(refusal(await edit($ as never, w, SLACK))).toBe('refused beneath')
  expect(w.cards).toEqual([])
  expect(w.judged()).toEqual([])
  w.ctl.refuse = false
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c2'))).toContain('The area check held this Edit')
})

test('a quiet file is claimed: a second edit to it in the session is not judged again', KIT, async ($, on) => {
  const w = world($, on)
  expect((await edit($ as never, w, `${APP}/src/pay/stripe.ts`)).result).toBe('done')
  await edit($ as never, w, `${APP}/src/pay/stripe.ts`, {}, 'c2')
  expect(w.judged().length).toBe(1)
  expect(w.passed.length).toBe(2)
})

// A shell write was not judged here until #2142, which holds it: see the shell tests at the end.
test('a new file, a docs file and a file in no checkout are not judged (decisions 2 and 3)', KIT, async ($, on) => {
  const w = world($, on)
  await $.tool.call({ tool: 'Write', tool_use_id: 'c1', file_path: `${APP}/src/new.ts`, content: 'x' } as never)
  await edit($ as never, w, `${APP}/docs/x.md`)
  await edit($ as never, w, '/elsewhere/a.ts')
  await w.clock.settle()
  expect(w.judged()).toEqual([])
  expect(w.passed.length).toBe(3)
})

test("an issue the session's branch names is left out, and was its only match, so the file is quiet (decision 5)", KIT, async ($, on) => {
  const w = world($, on, { branch: 'fix/41-slack' })
  await edit($ as never, w, `${APP}/src/lib/slack.ts`)
  expect(w.judged()[0]).toMatchObject({ decision: 'quiet', why: [], shown: [], excluded: [41], own: [41] })
})

test("an issue the session's /goal names is left out too", KIT, async ($, on) => {
  const w = world($, on, { branch: 'feature', goal: 'Finish #41 today' })
  await edit($ as never, w, `${APP}/src/lib/slack.ts`)
  expect(w.judged()[0]).toMatchObject({ decision: 'quiet', excluded: [41], own: [41], goal: 'set' })
})

test('an unlabelled issue naming the file is logged but does not hold it', KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, `${APP}/src/pay/stripe.ts`)
  expect(w.judged()[0]).toMatchObject({ decision: 'quiet', matches: [{ n: 42, how: 'basename', structural: [], priority: null }] })
})


test('a file across the growth bar is held by growth, with its rough growth line', KIT, async ($, on) => {
  const w = world($, on)
  const r = await edit($ as never, w, `${APP}/src/big.ts`)
  expect(refusal(r)).toContain('Rough: grew 800 lines net in 90 days, about 2400 lines now, 1 commit titles saying fix.')
  expect(w.judged()[0]).toMatchObject({ decision: 'held', why: ['growth'], growth: { net: 800, size: 2400, fixes: 1, rank: 1, crosses: true } })
})

test('a subagent is judged for itself: a quiet file the main session judged is judged again under its id (decision 8)', KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, `${APP}/src/pay/stripe.ts`)
  await edit($ as never, w, `${APP}/src/pay/stripe.ts`, { agentId: 'a1' }, 'c2')
  await edit($ as never, w, `${APP}/src/pay/stripe.ts`, { agentId: 'a1' }, 'c3')
  expect(w.judged().map(r => r.agent)).toEqual([null, 'a1'])
  expect(w.passed.length).toBe(3)
})

test('issues are cached per repository for an hour, then read again', KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, `${APP}/src/lib/slack.ts`)
  await edit($ as never, w, `${APP}/src/big.ts`)
  expect(ghLists(w)).toBe(1)
  await w.clock.advance(ISSUES_TTL_MS + 1)
  await edit($ as never, w, `${APP}/src/pay/stripe.ts`)
  expect(ghLists(w)).toBe(2)
})


test('a wrong account is retried as each other account gh is logged in to (decision 12)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.gh = env => (env?.GH_TOKEN === 'tok-dan-work' ? { exitCode: 0, stdout: JSON.stringify(ISSUES), stderr: '' } : { exitCode: 1, stdout: '', stderr: 'GraphQL: Could not resolve to a Repository with the name dan/app.' })
  await edit($ as never, w, SLACK)
  expect(w.judged()[0]).toMatchObject({ decision: 'held', issues: { state: 'read' } })
})

test('issues no account can read are UNREAD with the reason: growth still holds, a quiet edit goes through unclaimed, and the failure is reused for ten minutes', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.gh = () => ({ exitCode: 1, stdout: '', stderr: 'error connecting to api.github.com' })
  await edit($ as never, w, `${APP}/src/big.ts`)
  expect(w.judged()[0]).toMatchObject({ decision: 'held', why: ['growth'], issues: { state: 'unread', why: 'error connecting to api.github.com' } })
  const asked = ghLists(w)
  expect((await edit($ as never, w, SLACK, {}, 'c2')).result).toBe('done')
  expect(ghLists(w)).toBe(asked)
  expect(w.judged()[1]).toMatchObject({ decision: 'quiet', issues: { state: 'unread' } })
  // Not claimed, since its issues were never read (decision 12): its next edit is judged again.
  await edit($ as never, w, SLACK, {}, 'c3')
  expect(w.judged().length).toBe(3)
  await w.clock.advance(UNREAD_TTL_MS + 1)
  await edit($ as never, w, `${APP}/src/pay/stripe.ts`, {}, 'c4')
  expect(ghLists(w)).toBeGreaterThan(asked)
})

test('a list that fills the limit is TRUNCATED, its own outcome', KIT, async ($, on) => {
  const many = Array.from({ length: ISSUE_LIMIT }, (_, i) => ({ number: i + 1000, title: '', body: '', labels: [] }))
  const w = world($, on, { issues: many })
  await edit($ as never, w, `${APP}/src/lib/slack.ts`)
  expect(w.judged()[0]).toMatchObject({ issues: { state: 'truncated', count: ISSUE_LIMIT } })
})

test('the path reader failing makes the issues UNREAD, saying so', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.pathsFails = true
  await edit($ as never, w, `${APP}/src/lib/slack.ts`)
  expect(w.judged()[0]).toMatchObject({ issues: { state: 'unread', why: 'the path reader failed: match-open-issues --paths: stdin is not JSON' } })
})


test("every read on the edit's path runs under one deadline below 75% of the budget, the growth read under its own limit, and a read past the deadline is UNREAD as timed out, the edit going on", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.gh = () => 'slow'
  const p = $.tool.call({ tool: 'Edit', tool_use_id: 'c1', file_path: SLACK, old_string: 'a', new_string: 'b' } as never)
  await w.clock.advance(DEADLINE_MS + 2000)
  expect(((await p) as R).result).toBe('done')
  const ofGrowthRead = (l: string) => growthReadLines(w).includes(l)
  expect(Math.max(...w.limits.filter(([l]) => !ofGrowthRead(l)).map(([, ms]) => ms))).toBeLessThanOrEqual(DEADLINE_MS)
  expect(w.limits.filter(([l]) => ofGrowthRead(l)).length).toBe(3)
  expect(Math.max(...w.limits.filter(([l]) => ofGrowthRead(l)).map(([, ms]) => ms))).toBeLessThanOrEqual(READ_LIMIT_MS)
  expect(w.judged()[0]).toMatchObject({ issues: { state: 'unread', why: `not read within ${DEADLINE_MS / 1000} seconds` } })
})

test('the ranking is reused for the same origin head on the same day, and made again when the head moves', KIT, async ($, on) => {
  const w = world($, on)
  await edit($ as never, w, `${APP}/src/lib/slack.ts`)
  await edit($ as never, w, `${APP}/src/big.ts`)
  expect(logsRun(w)).toBe(1)
  w.ctl.sha = 'ffff00'
  await edit($ as never, w, `${APP}/src/pay/stripe.ts`)
  expect(logsRun(w)).toBe(2)
})

test("a later edit sharing a growth read the first edit ran out of time for is judged by it once it finishes, within its own deadline", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.slowLogOnce = true
  const a = $.tool.call({ tool: 'Edit', tool_use_id: 'c1', file_path: SLACK, old_string: 'a', new_string: 'b' } as never)
  await w.clock.advance(3000)
  const b = $.tool.call({ tool: 'Edit', tool_use_id: 'c2', file_path: `${APP}/src/big.ts`, old_string: 'a', new_string: 'b' } as never)
  await w.clock.advance(DEADLINE_MS + 3000)
  await Promise.all([a, b])
  const [first, second] = w.judged()
  expect(first).toMatchObject({ path: 'src/lib/slack.ts', growth: { unread: `not read within ${DEADLINE_MS / 1000} seconds` } })
  expect(second).toMatchObject({ path: 'src/big.ts', decision: 'held', growth: { net: 800, crosses: true } })
})

const READ_LIMIT_MS = 45_000
const SLOW_LOG_MS = 9_100
const DAY_MS = 24 * 3_600_000
const BIG = `${APP}/src/big.ts`
const STRIPE = `${APP}/src/pay/stripe.ts`
const QUIET_NUMSTAT = ['\x1eSmall change', '10\t2\tsrc/big.ts'].join('\n')
const growthOf = (record: Record<string, unknown> | undefined) => (record?.growth ?? {}) as { unread?: string }

test("a growth read slower than an edit's deadline runs to its end and judges the next edit (#4595)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.logMs = SLOW_LOG_MS
  await editFor($ as never, w, STRIPE, 'c1', DEADLINE_MS + 100)
  expect(typeof growthOf(w.judged()[0]).unread).toBe('string')
  await w.clock.advance(3_000)
  const r = await editFor($ as never, w, BIG, 'c2', DEADLINE_MS + 100)
  expect(refusal(r)).toContain('Rough: grew 800 lines net in 90 days')
  expect(w.judged()[1]).toMatchObject({ path: 'src/big.ts', decision: 'held', why: ['growth'], growth: { net: 800, crosses: true } })
  expect(logsRun(w)).toBe(1)
})

test('a second first edit at the same head does not wait the growth deadline once a read for it finished (#4595)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.logMs = SLOW_LOG_MS
  await editFor($ as never, w, STRIPE, 'c1', DEADLINE_MS + 100)
  await w.clock.advance(3_000)
  await editFor($ as never, w, SLACK, 'c2', DEADLINE_MS + 100)
  await editFor($ as never, w, BIG, 'c3', DEADLINE_MS + 100)
  const [, second, third] = w.judged()
  expect(second).toMatchObject({ path: 'src/lib/slack.ts', growth: { net: 8, crosses: false } })
  expect(second?.ms as number).toBeLessThan(1_000)
  expect(third).toMatchObject({ path: 'src/big.ts', growth: { net: 800, crosses: true } })
  expect(third?.ms as number).toBeLessThan(1_000)
  expect(logsRun(w)).toBe(1)
})

test('an edit made while no growth read has ever finished is logged unread, never as no growth, and a file over the bar is held at its next edit once growth is read (#4595)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.logMs = SLOW_LOG_MS
  const first = await editFor($ as never, w, BIG, 'c1', DEADLINE_MS + 100)
  expect(first.result).toBe('done')
  expect(w.judged()[0]).toMatchObject({ path: 'src/big.ts', decision: 'quiet' })
  expect(Object.keys(growthOf(w.judged()[0]))).toEqual(['unread'])
  await w.clock.advance(3_000)
  const again = await editFor($ as never, w, BIG, 'c2', DEADLINE_MS + 100)
  expect(refusal(again)).toContain('Rough: grew 800 lines net in 90 days')
  expect(w.judged()[1]).toMatchObject({ path: 'src/big.ts', decision: 'held', why: ['growth'], growth: { crosses: true } })
})

test('a reading made at another head of the default branch judges an edit only while the read for the new head runs, and never settles the file (#4595)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.numstat = QUIET_NUMSTAT
  await editFor($ as never, w, STRIPE, 'c1', 100)
  w.ctl.sha = 'ffff00'
  w.ctl.numstat = undefined
  w.ctl.logMs = SLOW_LOG_MS
  const stoodIn = await editFor($ as never, w, BIG, 'c2', DEADLINE_MS + 100)
  expect(stoodIn.result).toBe('done')
  expect(w.judged()[1]).toMatchObject({ path: 'src/big.ts', decision: 'quiet', head: 'ffff00', growthHead: SHA, growth: { net: 8, crosses: false } })
  await w.clock.advance(3_000)
  const held = await editFor($ as never, w, BIG, 'c3', DEADLINE_MS + 100)
  expect(refusal(held)).toContain('Rough: grew 800 lines net in 90 days')
  expect(w.judged()[2]).toMatchObject({ path: 'src/big.ts', decision: 'held', why: ['growth'], head: 'ffff00', growth: { net: 800, crosses: true } })
  expect(w.judged()[2]?.growthHead).toBeUndefined()
  expect(logsRun(w)).toBe(2)
})

test('a kept growth reading is never used for another repository, another default branch or an older rule version, or once it is over a day old (#4595)', KIT, async () => {
  const kept = { key: rankingKey('dan/app', SHA, T0), repo: 'dan/app', rev: 'origin/main', rule: RULE_VERSION, at: T0 }
  const want = { repo: 'dan/app', rev: 'origin/main', sha: SHA, now: T0 + 60_000 }
  expect(readingUse(kept, want)).toBe('same')
  expect(readingUse(kept, { ...want, sha: 'ffff00' })).toBe('stand-in')
  expect(readingUse(kept, { ...want, now: T0 + DAY_MS })).toBe('stand-in')
  expect(readingUse(undefined, want)).toBe('none')
  expect(readingUse(kept, { ...want, repo: 'dan/other' })).toBe('none')
  expect(readingUse(kept, { ...want, rev: 'origin/master' })).toBe('none')
  expect(readingUse({ ...kept, rule: RULE_VERSION - 1 }, want)).toBe('none')
  expect(readingUse({ ...kept, rule: RULE_VERSION - 1 }, { ...want, sha: 'ffff00' })).toBe('none')
  expect(readingUse(kept, { ...want, sha: 'ffff00', now: T0 + DAY_MS + 1 })).toBe('none')
  expect(readingUse(kept, { ...want, sha: 'ffff00', now: T0 - 1 })).toBe('none')
})

test('two growth reads never run at once for one repository, and the read for a new head starts once the one before it has ended (#4595)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.logMs = SLOW_LOG_MS
  const a = $.tool.call({ tool: 'Edit', tool_use_id: 'c1', file_path: STRIPE, old_string: 'a', new_string: 'b' } as never)
  await w.clock.advance(1_000)
  w.ctl.sha = 'ffff00'
  const b = $.tool.call({ tool: 'Edit', tool_use_id: 'c2', file_path: SLACK, old_string: 'a', new_string: 'b' } as never)
  await w.clock.advance(1_000)
  const c = $.tool.call({ tool: 'Edit', tool_use_id: 'c3', file_path: SLACK, old_string: 'a', new_string: 'b' } as never)
  await w.clock.advance(DEADLINE_MS + 200)
  await Promise.all([a, b, c])
  expect(w.ctl.logsPeak).toBe(1)
  expect(logsRun(w)).toBe(1)
  const later = await editFor($ as never, w, BIG, 'c4', DEADLINE_MS + 100)
  expect(refusal(later)).toContain('Rough: grew 800 lines net in 90 days')
  expect(w.judged().at(-1)).toMatchObject({ path: 'src/big.ts', decision: 'held', head: 'ffff00', growthHead: SHA })
  expect(w.ctl.logsPeak).toBe(1)
  expect(logsRun(w)).toBe(2)
})

test('a growth read past its own limit is stopped, and the edit waiting on it is logged unread with why (#4595)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.logMs = READ_LIMIT_MS + 20_000
  await editFor($ as never, w, STRIPE, 'c1', DEADLINE_MS + 100)
  await w.clock.advance(READ_LIMIT_MS - DEADLINE_MS - 100 - 2_000)
  const r = await editFor($ as never, w, BIG, 'c2', DEADLINE_MS + 100)
  expect(r.result).toBe('done')
  expect(w.ctl.logLimits[0]).toBe(READ_LIMIT_MS)
  expect(Math.max(...w.ctl.logLimits.map(Number))).toBeLessThanOrEqual(READ_LIMIT_MS)
  expect(w.judged()[1]).toMatchObject({ path: 'src/big.ts', decision: 'quiet' })
  expect(Object.keys(growthOf(w.judged()[1]))).toEqual(['unread'])
  expect(growthOf(w.judged()[1]).unread).toContain(`git log was still running after ${READ_LIMIT_MS} ms`)
  expect(w.ctl.logsPeak).toBe(1)
  expect(logsRun(w)).toBe(2)
})

test('a folder write judged while an older reading stands in is held as unread, so a file added at the new head is never passed over (#4595)', KIT, async ($, on) => {
  const w = world($, on, { issues: [...ISSUES, GEN_ISSUE] })
  await editFor($ as never, w, STRIPE, 'c1', 100)
  w.ctl.sha = 'ffff00'
  w.ctl.folders.push(`${APP}/gen`)
  w.ctl.tracked = [TRACKED, 'gen/f1.ts'].join('\n')
  w.files[`${APP}/gen/f1.ts`] = 'x'
  w.ctl.logMs = SLOW_LOG_MS
  const p = $.tool.call({ tool: 'Bash', tool_use_id: 'b1', command: FIND_GEN } as never)
  await w.clock.advance(DEADLINE_MS + 100)
  const why = refusal((await p) as R)
  await w.clock.advance(3_000)
  expect(why).toContain('gen reaches every file under it')
  expect(why).toContain('cannot be listed')
  expect(w.records().find(x => x.kind === 'unread')).toMatchObject({ word: 'gen', decision: 'held' })
})

test("an edit judged by an older reading is matched to its issues without that reading's list of tracked files, so a file removed since cannot hide an issue naming the edited one (#4595)", KIT, async ($, on) => {
  const twin: Issue = { number: 60, title: 'Split the big module', body: 'big.ts does everything', labels: [{ name: 'tech-debt' }, { name: 'priority-p2' }] }
  const w = world($, on, { issues: [...ISSUES, twin] })
  w.ctl.numstat = QUIET_NUMSTAT
  w.ctl.tracked = [TRACKED, 'legacy/big.ts'].join('\n')
  await editFor($ as never, w, STRIPE, 'c1', 100)
  w.ctl.sha = 'ffff00'
  w.ctl.tracked = TRACKED
  w.ctl.logMs = SLOW_LOG_MS
  const r = await editFor($ as never, w, BIG, 'c2', DEADLINE_MS + 100)
  expect(refusal(r).length).toBeGreaterThan(0)
  expect(w.judged()[1]).toMatchObject({ path: 'src/big.ts', decision: 'held', why: ['issues'], shown: [60], growthHead: SHA })
})

test('a folder write judged by a reading of the same head from an earlier day is judged by the files under it, whose list is current (#4595)', KIT, async ($, on) => {
  const w = genWorld($, on, 1)
  await editFor($ as never, w, STRIPE, 'c1', 100)
  await w.clock.advance(10 * 3_600_000)
  w.ctl.logMs = SLOW_LOG_MS
  const p = $.tool.call({ tool: 'Bash', tool_use_id: 'b1', command: FIND_GEN } as never)
  await w.clock.advance(DEADLINE_MS + 100)
  const held = refusal((await p) as R)
  await w.clock.advance(3_000)
  expect(held).toContain('which writes gen/f1.ts.')
  expect(w.records().filter(x => x.kind === 'unread')).toEqual([])
})

test("an edit judged by a reading of the same head from an earlier day keeps that reading's list of tracked files, which is current (#4595)", KIT, async ($, on) => {
  const twin: Issue = { number: 60, title: 'Split the big module', body: 'big.ts does everything', labels: [{ name: 'tech-debt' }, { name: 'priority-p2' }] }
  const w = world($, on, { issues: [...ISSUES, twin] })
  w.ctl.numstat = QUIET_NUMSTAT
  w.ctl.tracked = [TRACKED, 'legacy/big.ts'].join('\n')
  await editFor($ as never, w, STRIPE, 'c1', 100)
  await w.clock.advance(10 * 3_600_000)
  w.ctl.logMs = SLOW_LOG_MS
  const r = await editFor($ as never, w, BIG, 'c2', DEADLINE_MS + 100)
  expect(r.result).toBe('done')
  expect(w.judged()[1]).toMatchObject({ path: 'src/big.ts', decision: 'quiet', matches: [], head: SHA, growthHead: SHA })
})

test('an edit judged by an older reading says on its record why the read for the new head last failed (#4595)', KIT, async ($, on) => {
  const w = world($, on)
  await editFor($ as never, w, STRIPE, 'c1', 100)
  w.ctl.sha = 'ffff00'
  w.ctl.logMs = READ_LIMIT_MS + 20_000
  await editFor($ as never, w, SLACK, 'c2', DEADLINE_MS + 100)
  expect(w.judged()[1]).toMatchObject({ path: 'src/lib/slack.ts', head: 'ffff00', growthHead: SHA })
  expect(w.judged()[1]?.growthReadFailed).toBeUndefined()
  await w.clock.advance(READ_LIMIT_MS)
  await editFor($ as never, w, BIG, 'c3', DEADLINE_MS + 100)
  expect(w.judged()[2]).toMatchObject({ path: 'src/big.ts', decision: 'held', head: 'ffff00', growthHead: SHA, growthReadFailed: `git log was still running after ${READ_LIMIT_MS} ms` })
})

const THREE_FILES = "sed -i '' 's/a/b/' src/pay/stripe.ts src/lib/slack.ts src/big.ts"
const commandFor = async ($: { tool: { call: (e: never) => Promise<unknown> } }, w: ReturnType<typeof world>, command: string, id: string) => {
  let ended = false
  const p = $.tool.call({ tool: 'Bash', tool_use_id: id, command } as never).then(r => {
    ended = true
    return r as R
  })
  await w.clock.advance(DEADLINE_MS + 100)
  const inOneWait = ended
  for (let s = 0; s < 60 && !ended; s += 1) await w.clock.advance(1_000)
  return { inOneWait, r: await p }
}

test('a command writing three files waits once for a growth read that has not finished, and each file is logged unread with why (#4595)', KIT, async ($, on) => {
  const w = world($, on, { issues: [] })
  w.ctl.logMs = 30_000
  const { inOneWait, r } = await commandFor($ as never, w, THREE_FILES, 'b1')
  await w.clock.advance(30_000)
  expect(inOneWait).toBe(true)
  expect(r.result).toBe('done')
  expect(w.judged().map(x => x.path)).toEqual(['src/pay/stripe.ts', 'src/lib/slack.ts', 'src/big.ts'])
  for (const x of w.judged()) expect(growthOf(x).unread).toContain('not read within 7 seconds')
  expect(logsRun(w)).toBe(1)
})

test('a command writing three files waits once where the list of files outlasts its own limit too, and each file is logged saying the folder match was not done (#6081)', KIT, async ($, on) => {
  const w = world($, on, { issues: [] })
  w.ctl.logMs = 30_000
  w.ctl.listMs = 30_000
  const { inOneWait, r } = await commandFor($ as never, w, THREE_FILES, 'b1')
  await w.clock.advance(30_000)
  expect(inOneWait).toBe(true)
  expect(r.result).toBe('done')
  expect(w.judged().map(x => [x.path, x.files])).toEqual([
    ['src/pay/stripe.ts', { state: 'unlisted', why: 'git ls-tree was still running after 2000 ms' }],
    ['src/lib/slack.ts', { state: 'unlisted', why: 'not read within 7 seconds' }],
    ['src/big.ts', { state: 'unlisted', why: 'not read within 7 seconds' }],
  ])
})

test('a folder write judged by an earlier reading waits once for the unfinished growth read, however many files are under the folder (#4595)', KIT, async ($, on) => {
  const w = genWorld($, on, 3)
  await editFor($ as never, w, STRIPE, 'c1', 100)
  await w.clock.advance(10 * 3_600_000)
  w.ctl.logMs = 30_000
  const { inOneWait, r } = await commandFor($ as never, w, FIND_GEN, 'b1')
  await w.clock.advance(30_000)
  expect(inOneWait).toBe(true)
  expect(refusal(r)).toContain('which writes gen/f1.ts.')
  const under = w.judged().filter(x => String(x.path).startsWith('gen/'))
  expect(under.map(x => x.path)).toEqual(['gen/f1.ts', 'gen/f2.ts', 'gen/f3.ts'])
  for (const x of under) expect(x).toMatchObject({ head: SHA, growthHead: SHA })
})

test("the one wait is a command's own: a file it logged unread is held for its growth by the next call, which waits for the read itself (#4595)", KIT, async ($, on) => {
  const w = world($, on, { issues: [] })
  w.ctl.logMs = SLOW_LOG_MS
  const { inOneWait, r } = await commandFor($ as never, w, THREE_FILES, 'b1')
  expect(inOneWait).toBe(true)
  expect(r.result).toBe('done')
  expect(Object.keys(growthOf(w.judged()[2]))).toEqual(['unread'])
  const next = await editFor($ as never, w, BIG, 'c2', DEADLINE_MS + 100)
  expect(refusal(next)).toContain('Rough: grew 800 lines net in 90 days')
  expect(w.judged()[3]).toMatchObject({ path: 'src/big.ts', decision: 'held', why: ['growth'], growth: { crosses: true } })
  expect(logsRun(w)).toBe(1)
})

test("a later edit sharing an issue read that ran out of the first edit's time reads again, within its own deadline", KIT, async ($, on) => {
  const w = world($, on)
  let first = true
  w.ctl.gh = () => {
    if (!first) return { exitCode: 0, stdout: JSON.stringify(ISSUES), stderr: '' }
    first = false
    return 'slow'
  }
  const a = $.tool.call({ tool: 'Edit', tool_use_id: 'c1', file_path: `${APP}/src/big.ts`, old_string: 'a', new_string: 'b' } as never)
  await w.clock.advance(3000)
  const b = $.tool.call({ tool: 'Edit', tool_use_id: 'c2', file_path: SLACK, old_string: 'a', new_string: 'b' } as never)
  await w.clock.advance(DEADLINE_MS + 3000)
  await Promise.all([a, b])
  const [x, y] = w.judged()
  expect(x).toMatchObject({ path: 'src/big.ts', issues: { state: 'unread', why: `not read within ${DEADLINE_MS / 1000} seconds` } })
  expect(y).toMatchObject({ path: 'src/lib/slack.ts', decision: 'held', issues: { state: 'read' } })
})

// An edit the check could not judge is held, never let through (#4469). One such failure is
// a mod-kit reader left unanswered on a busy session, in Claude Code's words for that silence:
const SILENT = '$.modkit.branch: mod-kit did not answer within 10000ms'
const unjudgedIn = (w: ReturnType<typeof world>) => w.records(LOG).filter(r => r.kind === 'unjudged')

test('its own failure holds the edit, kept in a separate error file and said once a session; sent again once the check answers, it is judged as any edit is', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.branchThrows = 1
  w.ctl.branchError = SILENT
  expect(refusal(await edit($ as never, w, SLACK))).toBe(`The area check could not judge this Edit to src/lib/slack.ts (${SILENT}), so it is held: nothing was decided about it. Send it again, unchanged, and the check judges it then.`)
  expect(w.passed).toEqual([])
  expect(w.records(ERRORS)).toEqual([expect.objectContaining({ kind: 'error', session: 's1', path: SLACK, error: SILENT })])
  expect(w.logs.filter(l => l.includes('area check'))).toEqual([`The area check could not judge src/lib/slack.ts (${SILENT}), so it held the edit; the error is kept in ~/.claude-area-check/errors.jsonl.`])
  expect(w.cards).toEqual([expect.objectContaining({ toolUseId: 'c1', guard: 'Area check', reason: `The area check could not judge this Edit to src/lib/slack.ts (${SILENT}). Nothing was decided about it.` })])
  // The check answers now: the same edit is judged, and held for what the area's facts say.
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c2'))).toContain('The area check held this Edit')
  expect(w.judged()[0]).toMatchObject({ path: 'src/lib/slack.ts', decision: 'held' })
  expect(w.passed).toEqual([])
})

test('a second failure in a row offers the decision as well as the wait; decided, the edit goes through once, on record, and the failure after it is held again', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.branchThrows = true
  w.ctl.branchError = SILENT
  await edit($ as never, w, SLACK)
  // One failure offers no decision, and one sent anyway is refused.
  expect(refusal(await decide($ as never, { call: 'c1', decision: 'proceed', reason: REASON }))).toContain('No edit of yours is held under c1')
  const second = refusal(await edit($ as never, w, SLACK, {}, 'c2'))
  expect(second).toContain('The area check could not judge this Edit to src/lib/slack.ts a second time')
  expect(second).toContain('mcp__area-check__decide with {"call": "c2", "decision": "proceed", "reason": "<why this change adds no structural problem to the file>"}')
  expect(w.passed).toEqual([])
  // Only proceed, with a real reason, and only by whoever was held.
  expect(refusal(await decide($ as never, { call: 'c2', decision: 'fold', issue: 41 }))).toBe('This Edit to src/lib/slack.ts could not be judged, so there is nothing to fold a fix into or restructure: decide proceed with a reason, or wait a minute and send it again, unchanged.')
  expect(refusal(await decide($ as never, { call: 'c2', decision: 'proceed', reason: 'n/a' }))).toContain('is a placeholder')
  expect(refusal(await decide($ as never, { call: 'c2', decision: 'proceed', reason: REASON }, { agentId: 'a1' }))).toContain('No edit of yours is held under c2')
  expect(w.passed).toEqual([])
  expect((await decide($ as never, { call: 'c2', decision: 'proceed', reason: REASON })).result).toBe('Recorded: this Edit to src/lib/slack.ts goes ahead once without being judged. Send it again, unchanged.')
  expect((await edit($ as never, w, SLACK, {}, 'c3')).result).toBe('done')
  expect(w.passed).toEqual([`Edit ${SLACK}`])
  expect(unjudgedIn(w)).toEqual([expect.objectContaining({ v: 1, kind: 'unjudged', session: 's1', agent: null, path: SLACK, why: SILENT, decision: 'proceed', reason: REASON, times: 2 })])
  // The pass is spent: the next failure is held as a first one.
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c4'))).toContain('so it is held: nothing was decided about it')
  expect(w.passed).toEqual([`Edit ${SLACK}`])
})

test('a decision taken while the check was failing is dropped once the check answers, so the edit is judged', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.branchThrows = 2
  await edit($ as never, w, SLACK)
  await edit($ as never, w, SLACK, {}, 'c2')
  await decide($ as never, { call: 'c2', decision: 'proceed', reason: REASON })
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c3'))).toContain('The area check held this Edit')
  // The check fails again later: the earlier decision does not let that edit through.
  w.ctl.branchThrows = true
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c4'))).toContain('so it is held: nothing was decided about it')
  expect(w.passed).toEqual([])
  expect(unjudgedIn(w)).toEqual([])
})

test('a subagent\'s edit that could not be judged is held for it, counted for it and decided by it alone', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.branchThrows = true
  await edit($ as never, w, SLACK, { agentId: 'a1' })
  // The main session's failure on the same file is its own first one.
  expect(refusal(await edit($ as never, w, SLACK, {}, 'm1'))).toContain('so it is held: nothing was decided about it')
  expect(refusal(await edit($ as never, w, SLACK, { agentId: 'a1' }, 'c2'))).toContain('a second time')
  expect(refusal(await decide($ as never, { call: 'c2', decision: 'proceed', reason: REASON }))).toContain('No edit of yours is held under c2')
  await decide($ as never, { call: 'c2', decision: 'proceed', reason: REASON }, { agentId: 'a1' })
  expect((await edit($ as never, w, SLACK, { agentId: 'a1' }, 'c3')).result).toBe('done')
  expect(unjudgedIn(w)).toEqual([expect.objectContaining({ agent: 'a1', path: SLACK, decision: 'proceed' })])
  expect(w.passed.length).toBe(1)
})

test('a failure long after the last one is a first failure again', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.branchThrows = true
  await edit($ as never, w, SLACK)
  await w.clock.advance(RETRY_WINDOW_MS)
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c2'))).toContain('so it is held: nothing was decided about it')
})

test('a checkout whose branch git failed to read holds the edit', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.branchSays = { root: APP, main: APP, unreadable: 'git could not read the branch: aborted: still running after 3000ms' }
  expect(refusal(await edit($ as never, w, SLACK))).toContain('The area check could not judge this Edit to src/lib/slack.ts (git could not read the branch: aborted: still running after 3000ms), so it is held')
  expect(refusal(await bash($ as never, w, 'echo hi > "$OUT/big.ts"'))).toContain('The area check could not judge this Bash command (git could not read the branch: aborted: still running after 3000ms), so it is held')
  expect(w.passed).toEqual([])
})

test('a command held because the file it writes could not be judged is said as that, and never as the shell reader failing', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.branchThrows = true
  w.ctl.branchError = SILENT
  expect(refusal(await bash($ as never, w, "sed -i '' 's/a/b/' src/lib/slack.ts"))).toContain(`The area check could not judge this Bash command (${SILENT}), so it is held`)
  expect(w.logs.filter(l => l.includes('area check'))).toEqual([`The area check could not judge a shell command (${SILENT}), so it held the command; the error is kept in ~/.claude-area-check/errors.jsonl.`])
})

const FIND_SED = "find src -name '*.ts' -exec sed -i '' 's/a/b/' {} +"

test('a command reaching a folder whose files could not be listed twice in a row is offered the decision, and decided, goes through once', KIT, async ($, on) => {
  const w = world($, on)
  // The folder itself passes by rule (it is no source file); listing what is under it is what fails.
  w.ctl.branchSays = { root: APP, main: null, unreadable: 'git could not list its worktrees: aborted' }
  expect(refusal(await bash($ as never, w, FIND_SED))).toContain('so it is held: nothing was decided about it')
  expect(refusal(await bash($ as never, w, FIND_SED, {}, 'f2'))).toContain('The area check could not judge this Bash command a second time')
  expect((await decide($ as never, { call: 'f2', decision: 'proceed', reason: REASON })).result).toBe('Recorded: this Bash command goes ahead once without being judged. Send it again, unchanged.')
  expect((await bash($ as never, w, FIND_SED, {}, 'f3')).result).toBe('done')
  expect(w.passed).toEqual([`Bash ${FIND_SED}`])
  expect(unjudgedIn(w)).toEqual([expect.objectContaining({ kind: 'unjudged', decision: 'proceed', reason: REASON, times: 2 })])
})

test('a file under a folder that is judged after all drops the decision taken while it could not be', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.existsFails.push(`${APP}/src/big.ts`, SLACK, `${APP}/src/pay/stripe.ts`)
  await bash($ as never, w, SRC_SCRIPT)
  expect(refusal(await bash($ as never, w, SRC_SCRIPT, {}, 'g2'))).toContain('a second time')
  await decide($ as never, { call: 'g2', decision: 'proceed', reason: REASON })
  // The looks answer now: the folder's files are judged, and held for what the facts say.
  w.ctl.existsFails.splice(0)
  expect(refusal(await bash($ as never, w, SRC_SCRIPT, {}, 'g3'))).toContain('The area check held')
  // The looks fail again: the decision taken earlier lets nothing through.
  w.ctl.existsFails.push(`${APP}/src/big.ts`, SLACK, `${APP}/src/pay/stripe.ts`)
  expect(refusal(await bash($ as never, w, SRC_SCRIPT, {}, 'g4'))).toContain('could not judge')
  expect(w.passed).toEqual([])
  expect(unjudgedIn(w)).toEqual([])
})

test('in a checkout whose branch git failed to read, a file that is neither source nor test passes by rule, as it does anywhere', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.branchSays = { root: APP, main: APP, unreadable: 'git could not read the branch: aborted: still running after 3000ms' }
  expect((await edit($ as never, w, `${APP}/docs/x.md`)).result).toBe('done')
  expect(w.records(ERRORS)).toEqual([])
  expect(unjudgedIn(w)).toEqual([])
})

test('a detached head is a state of the checkout, not a failure: the edit passes, said in the log', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.branchSays = { root: APP, main: APP, unreadable: 'a detached head names no branch', isDetached: true }
  expect((await edit($ as never, w, SLACK)).result).toBe('done')
  expect(unjudgedIn(w)).toEqual([expect.objectContaining({ path: 'src/lib/slack.ts', why: 'a detached head names no branch' })])
  expect(w.records(ERRORS)).toEqual([])
})

// The mod's own store refusing its reads and writes while `down()` says so: every key of it, or the
// list of calls not judged alone.
const storeDown = (on: Parameters<typeof world>[1], down: () => boolean, key?: string) => {
  const refused = (e: unknown) => down() && (e as { plugin?: string }).plugin === 'area-check' && (key === undefined || (e as { key?: string }).key === key)
  on('state.get', async ($, e, next) => (refused(e) ? ({ deny: 'state store unavailable' } as never) : next(e)))
  on('state.set', async ($, e, next) => (refused(e) ? ({ deny: 'state store unavailable' } as never) : next(e)))
}

test('with its store down, a call the check could not judge still reaches the decision: held, held again with the decision offered, then let through once on a reason, on record', KIT, async ($, on) => {
  const w = world($, on)
  storeDown(on, () => true)
  expect(refusal(await edit($ as never, w, SLACK))).toContain('so it is held: nothing was decided about it. Send it again, unchanged')
  const second = refusal(await edit($ as never, w, SLACK, {}, 'c2'))
  expect(second).toContain('The area check could not judge this Edit to src/lib/slack.ts a second time')
  expect(second).toContain('mcp__area-check__decide with {"call": "c2", "decision": "proceed", "reason": "<why this change adds no structural problem to the file>"}')
  expect(w.passed).toEqual([])
  expect(refusal(await decide($ as never, { call: 'c2', decision: 'proceed', reason: 'n/a' }))).toContain('is a placeholder')
  expect((await decide($ as never, { call: 'c2', decision: 'proceed', reason: REASON })).result).toBe('Recorded: this Edit to src/lib/slack.ts goes ahead once without being judged. Send it again, unchanged.')
  expect((await edit($ as never, w, SLACK, {}, 'c3')).result).toBe('done')
  expect(w.passed).toEqual([`Edit ${SLACK}`])
  expect(unjudgedIn(w)).toEqual([expect.objectContaining({ kind: 'unjudged', path: SLACK, decision: 'proceed', reason: REASON, times: 2 })])
  // The pass is spent: the next failure is held as a first one.
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c4'))).toContain('so it is held: nothing was decided about it')
  expect(w.passed).toEqual([`Edit ${SLACK}`])
})

test('a count kept while the store was down carries over once the store answers again', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.branchThrows = true
  let down = true
  storeDown(on, () => down)
  expect(refusal(await edit($ as never, w, SLACK))).toContain('so it is held: nothing was decided about it')
  down = false
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c2'))).toContain('a second time')
  expect(w.passed).toEqual([])
})

test('a decision taken while the list could not be kept is dropped once the check answers, as one in the store is', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.branchThrows = 2
  storeDown(on, () => true, 'unjudged')
  await edit($ as never, w, SLACK)
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c2'))).toContain('a second time')
  await decide($ as never, { call: 'c2', decision: 'proceed', reason: REASON })
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c3'))).toContain('The area check held this Edit')
  w.ctl.branchThrows = true
  expect(refusal(await edit($ as never, w, SLACK, {}, 'c4'))).toContain('so it is held: nothing was decided about it')
  expect(w.passed).toEqual([])
  expect(unjudgedIn(w)).toEqual([])
})

// The count behind "no edit passes unjudged" (#4469): the ways this world can make the check fail
// while it judges, each sent as the call it fails. A way added to the world is added here.
const SRC_SCRIPT = 'python3 rewrite.py src/'
const FAULTS: [string, (w: ReturnType<typeof world>) => void, 'edit' | string][] = [
  ['mod-kit\'s branch reader left unanswered, for an edit', w => { w.ctl.branchThrows = true; w.ctl.branchError = SILENT }, 'edit'],
  ['mod-kit\'s branch reader left unanswered, for a command naming the file', w => { w.ctl.branchThrows = true; w.ctl.branchError = SILENT }, "sed -i '' 's/a/b/' src/lib/slack.ts"],
  ['mod-kit\'s branch reader left unanswered, for a command whose file cannot be named', w => { w.ctl.branchThrows = true; w.ctl.branchError = SILENT }, 'echo hi > "$OUT/big.ts"'],
  ['mod-kit\'s branch reader left unanswered, for a command reaching a folder', w => { w.ctl.branchThrows = true; w.ctl.branchError = SILENT }, "find src -name '*.ts' -exec sed -i '' 's/a/b/' {} +"],
  ['mod-kit\'s shell reader left unanswered', w => { w.ctl.writesThrows = true }, "sed -i '' 's/a/b/' src/lib/slack.ts"],
  ['a branch git failed to read, for an edit', w => { w.ctl.branchSays = { root: APP, main: APP, unreadable: 'git could not list its worktrees: aborted' } }, 'edit'],
  ['a branch git failed to read, for a command reaching a folder', w => { w.ctl.branchSays = { root: APP, main: null, unreadable: 'git could not list its worktrees: aborted' } }, "find src -name '*.ts' -exec sed -i '' 's/a/b/' {} +"],
  ['the look for the edited file refused', w => { w.ctl.existsFails.push(SLACK) }, 'edit'],
  ['the look for every file under a folder refused', w => { w.ctl.existsFails.push(`${APP}/src/big.ts`, SLACK) }, SRC_SCRIPT],
  ['the session\'s folder unreadable', w => { w.ctl.cwdThrows = true }, "sed -i '' 's/a/b/' src/lib/slack.ts"],
]
for (const [name, plant, send] of FAULTS) {
  test(`a check that fails holds the call: ${name}`, KIT, async ($, on) => {
    const w = world($, on)
    plant(w)
    const r = send === 'edit' ? await edit($ as never, w, SLACK) : await bash($ as never, w, send)
    expect(w.passed).toEqual([])
    expect(refusal(r)).toContain('could not')
  })
}

test('a log that cannot be written is an error of its own, kept in the error file, and the hold still stands', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.logFails = true
  expect(refusal(await edit($ as never, w, SLACK))).toContain('The area check held this Edit')
  expect(w.records(ERRORS)[0]).toMatchObject({ kind: 'error', error: 'the log could not be written: No space left on device' })
})

test('a session start sweeps issue lists unread for a week and answers past their week, and keeps a question still waiting on Dan', KIT, async ($, on) => {
  const w = world($, on)
  w.store['issues:dan/old'] = { at: T0 - SWEEP_MS, state: 'read', count: 0, issues: [] }
  w.store['question:dan/app\nsrc/old.ts'] = { state: 'answered', answer: 'Proceed anyway', at: T0 - ANSWER_MS, issues: [1] }
  w.store['question:dan/app\nsrc/wait.ts'] = { state: 'pending', at: T0 - ANSWER_MS * 2, issues: [1], session: 's0', call: 'c0', agent: null }
  await $.session.start({ cwd: APP, surface: 'terminal', isInteractive: true } as never)
  await w.clock.settle()
  expect(Object.keys(w.store).sort()).toEqual(['issues:dan/app', 'question:dan/app\nsrc/wait.ts'])
})

test('the decide tool is offered at every session start, a headless one included, since subagents decide with it too', KIT, async ($, on) => {
  const w = world($, on)
  await $.session.start({ cwd: APP, surface: 'terminal', isInteractive: false } as never)
  await w.clock.settle()
  expect(w.tools).toEqual(['decide'])
})

test('the decide tool says it decides a held command as well as a held edit, and that the held call is sent again', KIT, async ($, on) => {
  const w = world($, on)
  await $.session.start({ cwd: APP, surface: 'terminal', isInteractive: false } as never)
  await w.clock.settle()
  expect(w.toolDescriptions.decide).toContain('first edit or command')
  expect(w.toolDescriptions.decide).toContain('send the held call again')
})

// #2142: a shell command writing a file is held as its first edit would be, the files it writes as
// mod-kit's reader answered them (WRITES, measured), so python, sed or a heredoc is no way round the check.
// `bash` is the world's: a Bash call as Claude sends it, its result settled.
const SED = "sed -i '' 's/a/b/' src/lib/slack.ts"
const BUILT = 'echo hi > "$OUT/big.ts"'
// The commands WRITES records for #2254 and #2246.
const NOTE = 'bash ~/.claude/hooks/lib/issue-spool.sh note . "reads $PWD and every *.ts file, so why?" "builder 2254"'
const COPY_NOTE = 'bash payload/hooks/lib/issue-spool.sh note . "reads $PWD and every *.ts file, so why?" "builder 2254"'
const APPEND = 'bash ~/.claude/hooks/lib/issue-spool.sh append . "$RECORD"'
const LONG = `echo hi > "$OUT/${'a'.repeat(300)}.ts"`

test('a shell command writing a file a structural issue names is held as its first edit would be, and goes ahead once decided', KIT, async ($, on) => {
  const w = world($, on)
  const r = await bash($ as never, w, SED)
  const why = refusal(r)
  expect(why).toContain('The area check held this Bash command, which writes src/lib/slack.ts.')
  expect(why).toContain('#41 (p2, tech-debt)')
  expect(why).toContain(`${DECIDE_TOOL} with {"call": "b1", "decision": "proceed"`)
  expect(why).toContain('Then send the Bash command again, unchanged.')
  expect(w.passed).toEqual([])
  expect(w.cards).toEqual([expect.objectContaining({ toolUseId: 'b1', guard: 'Area check' })])
  expect(w.judged()[0]).toMatchObject({ path: 'src/lib/slack.ts', decision: 'held', agent: null })
  const d = await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON })
  expect(said(d)).toContain('Send the Bash command again, unchanged.')
  expect((await bash($ as never, w, SED, {}, 'b2')).result).toBe('done')
  // The file is claimed for the session, whichever tool writes it next.
  expect((await edit($ as never, w, SLACK, {}, 'c3')).result).toBe('done')
  expect(w.judged().length).toBe(1)
})

test('Fold in on a held shell command says to send the Bash command again, naming it as the hold did', KIT, async ($, on) => {
  const w = world($, on)
  await bash($ as never, w, SED)
  w.ctl.answer = 'Fold in'
  const s = said(await askDan($ as never, 'b1'))
  expect(s).toContain('"decision": "fold"')
  expect(s).toContain('Send the Bash command again, unchanged.')
  expect(s).not.toContain('send the Bash again')
})

test('a shell command writing no file, a new file or only files that are no source runs unjudged, asking nothing of GitHub', KIT, async ($, on) => {
  const w = world($, on)
  for (const [i, c] of ['npm test', 'grep -n x src/big.ts > /tmp/out.txt', 'echo x > src/new.ts', 'echo x > "$OUT/log.txt"', 'rm src/big.ts'].entries())
    expect((await bash($ as never, w, c, {}, `b${i}`)).result).toBe('done')
  expect(ghLists(w)).toBe(0)
  expect(w.judged().length).toBe(0)
})

// #3323: mod-kit's write reader gives a program it does not know, handed a word that spells a path,
// as a run marked unknown. The area check leaves those out (Dan, 2026-11-21, "Leave the area check
// out for now (Recommended)"): in 35 days of this Mac's records such a program was handed a source
// file or a folder in a checkout in 726 calls, 713 of them a folder, gh 633 times (the value of an
// option that happens to name a folder where it ran, `state` in `--json state`) and `claude plugin
// test <folder>` 80 times, and a folder holding more than 25 files the area check could hold is held
// as a write that cannot be named. So gh gets its own reading first (#3412). Until then each such command
// gets the verdict it got with the reader as it stood on main before #3323, which MAIN_WRITES
// records for the commands below (measured from the reader at commit 3cf551888f on 2026-11-21).
const MAIN_NOTHING = { files: [], changes: [], unnamed: [] }
const MAIN_SLACK = { files: [{ word: 'src/lib/slack.ts', path: '/w/app/src/lib/slack.ts', edits: true }], changes: [], unnamed: [] }
const MAIN_WRITES: Record<string, unknown> = {
  'gh pr view 5 --json state': MAIN_NOTHING,
  'claude plugin test src': MAIN_NOTHING,
  'swiftc -o out App/Main.swift': MAIN_NOTHING,
  'prettier --write src/big.ts': MAIN_NOTHING,
  'mystery src/': MAIN_NOTHING,
  'rg --pre ./tool x src/big.ts': MAIN_NOTHING,
  "sed -i '' 's/a/b/' src/lib/slack.ts": MAIN_SLACK,
  "prettier --write src/big.ts && sed -i '' 's/a/b/' src/lib/slack.ts": MAIN_SLACK,
}
test('a command with a program the write reader does not know gets the verdict it got with the reader as it stood on main (#3323)', KIT, async ($, on) => {
  // A checkout in which everything these commands are handed could be held: a `state` folder holding
  // a file an open structural issue names, a Swift file that grew fast, and src, which holds both
  // kinds.
  const w = world($, on, { issues: [...ISSUES, { number: 43, title: 'Split the store', body: 'state/store.ts:1-90 does two jobs', labels: [{ name: 'tech-debt' }, { name: 'priority-p2' }] }] })
  w.ctl.folders.push(`${APP}/state`, `${APP}/App`)
  w.files[`${APP}/state/store.ts`] = 'x'
  w.files[`${APP}/App/Main.swift`] = 'x'
  w.ctl.tracked = `${TRACKED}\nstate/store.ts\nApp/Main.swift`
  w.ctl.numstat = ['\x1efix: stop the crash (#3)', '900\t100\tsrc/big.ts', '900\t100\tApp/Main.swift', '\x1eSmall change', '10\t2\tsrc/lib/slack.ts'].join('\n')
  w.ctl.lines = 'origin/main:src/big.ts:2400\norigin/main:App/Main.swift:2400\n'
  const verdict = async (command: string, id: string) => {
    const from = { judged: w.judged().length, cards: w.cards.length, errors: w.records(ERRORS).length }
    const r = await bash($ as never, w, command, {}, id)
    return {
      ran: r.result === 'done',
      // What it was held for: the hold's first sentence, which names the file.
      held: r.result === 'done' ? '' : (refusal(r).split('. ')[0] ?? ''),
      judged: w.judged().slice(from.judged).map(j => `${String(j.path)} ${String(j.decision)}`),
      cards: w.cards.length - from.cards,
      errors: w.records(ERRORS).length - from.errors,
    }
  }
  const unknown = ['gh pr view 5 --json state', 'claude plugin test src', 'swiftc -o out App/Main.swift', 'prettier --write src/big.ts', 'mystery src/', 'rg --pre ./tool x src/big.ts']
  // Controls, so the comparison is seen to carry a hold: a write the reader named before #3323 is
  // held with either reader, alone and beside a program the reader does not know.
  const writes = ["sed -i '' 's/a/b/' src/lib/slack.ts", "prettier --write src/big.ts && sed -i '' 's/a/b/' src/lib/slack.ts"]
  for (const [i, command] of [...unknown, ...writes].entries()) {
    w.ctl.writesAs = MAIN_WRITES
    const main = await verdict(command, `m${i}`)
    w.ctl.writesAs = undefined
    // The reader this mod ships with marks a run in every one of them but the plain write (the first
    // test in this file holds the copy to WRITES, which records the mark), so the same verdict is the
    // area check leaving the run out, never a reader that marked nothing.
    expect({ command, marked: commandWrites(command, APP, HOME).runs?.some(r => r.unknown) === true }).toEqual({ command, marked: command !== writes[0] })
    expect({ command, now: await verdict(command, `n${i}`) }).toEqual({ command, now: main })
    if (unknown.includes(command)) expect({ command, main }).toEqual({ command, main: { ran: true, held: '', judged: [], cards: 0, errors: 0 } })
    else expect({ command, main }).toMatchObject({ command, main: { ran: false, held: 'The area check held this Bash command, which writes src/lib/slack.ts', judged: ['src/lib/slack.ts held'] } })
  }
})

// So such a command costs no look at git either, whatever it is handed: a look that failed would be
// said, so none said is none made. A program that only reads never did.
test('a program the write reader does not know, or one that only reads, costs no look at git whatever it is handed (#3323)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.branchThrows = true
  const commands = ['cat src/big.ts', 'grep -n x src/big.ts', 'wc -l src/big.ts', '[ -f src/big.ts ]', 'gh pr view 5', 'sleep 2', 'npm test', 'mystery notes.md', 'prettier --write src/big.ts', 'mystery src/']
  for (const [i, c] of commands.entries()) expect({ c, result: (await bash($ as never, w, c, {}, `w${i}`)).result }).toEqual({ c, result: 'done' })
  expect(w.judged().length).toBe(0)
  expect(w.records(ERRORS)).toEqual([])
  // Control: a write of the same file is still looked up, so the failed look is said and holds it (#4469).
  expect(refusal(await bash($ as never, w, 'truncate -s 0 src/big.ts', {}, 'w99'))).toContain('The area check could not judge this Bash command (git could not be asked)')
  expect(w.records(ERRORS).length).toBe(1)
})

// #3323 (Dan, 2026-11-21, "Yes, in the same change (Recommended)"): unpacking an archive was read as
// writing nothing. The reader now gives it as a write, not as a run marked unknown, so the area
// check judges it with the rules it already had: a member named on the command line as a write of
// that file, and an unpack into a folder as a write whose files cannot be named, as a download a
// server names already was (`curl -OJ`), landing in the checkout of the folder unpacked into.
test('an unpack naming a held file as a member, or into a checkout that could hold a file, is held; a listing runs (#3323)', KIT, async ($, on) => {
  const w = world($, on)
  expect((await bash($ as never, w, 'tar -tzf /tmp/a.tgz')).result).toBe('done')
  expect(w.judged().length).toBe(0)
  const member = refusal(await bash($ as never, w, 'tar -xzf /tmp/a.tgz src/big.ts', {}, 'b2'))
  expect(member).toContain('The area check held this Bash command, which writes src/big.ts.')
  const into = refusal(await bash($ as never, w, 'tar -xzf /tmp/a.tgz -C src', {}, 'b3'))
  expect(into).toContain('an archive tar unpacks writes files its words do not name')
})

test('a shell command whose file cannot be read is held saying so, may not restructure, and the unchanged command runs once it proceeds', KIT, async ($, on) => {
  const w = world($, on)
  const why = refusal(await bash($ as never, w, BUILT))
  expect(why).toContain('cannot be read')
  expect(why).toContain('$OUT/big.ts')
  expect(why).toContain('Edit or Write')
  expect(w.passed).toEqual([])
  expect(w.records().find(x => x.kind === 'unread')).toMatchObject({ v: 1, session: 's1', agent: null, repo: 'dan/app', word: '$OUT/big.ts', decision: 'held' })
  expect(refusal(await decide($ as never, { call: 'b1', decision: 'restructure' }))).toContain('Edit or Write')
  const d = await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON })
  expect(said(d)).toContain('Send the Bash command again, unchanged.')
  expect((await bash($ as never, w, BUILT, {}, 'b2')).result).toBe('done')
  // Another command is decided on its own.
  expect(refusal(await bash($ as never, w, 'echo hi > "$OUT/other.ts"', {}, 'b3'))).toContain('cannot be read')
})

test('a held command naming no file can be folded into an open structural issue the hold listed, recorded with its number, and never into one it did not list (#2706)', KIT, async ($, on) => {
  // #41 is an open tech-debt issue naming src/lib/slack.ts; #42 names a file but is no structural issue.
  const w = world($, on)
  const why = refusal(await bash($ as never, w, BUILT))
  expect(why).toContain('cannot be read')
  expect(why).toContain('"decision": "fold", "issue": <one of #41>')
  expect(refusal(await decide($ as never, { call: 'b1', decision: 'fold', issue: 42 }))).toContain('#41')
  expect(refusal(await decide($ as never, { call: 'b1', decision: 'fold', issue: 99 }))).toContain('#41')
  expect(w.records().filter(x => x.kind === 'decided')).toEqual([])
  expect(refusal(await bash($ as never, w, BUILT, {}, 'b2'))).toContain('cannot be read')
  const d = await decide($ as never, { call: 'b2', decision: 'fold', issue: 41 })
  expect(said(d)).toContain('#41 is folded into this work')
  expect(said(d)).toContain('Send the Bash command again, unchanged.')
  expect(w.records().find(x => x.kind === 'decided')).toMatchObject({ v: 3, decision: 'fold', issue: 41, path: '$OUT/big.ts', call: 'b2' })
  // The unchanged command then runs, as it would after proceed; another is judged on its own.
  expect((await bash($ as never, w, BUILT, {}, 'b3')).result).toBe('done')
  expect(refusal(await bash($ as never, w, 'echo hi > "$OUT/other.ts"', {}, 'b4'))).toContain('cannot be read')
})

test('a held command naming no file lists the session\'s own structural issue too, so its own restructure can be folded in (#2706)', KIT, async ($, on) => {
  // The branch is #41's own, so #41 does not hold; the fast growing src/big.ts still holds the command.
  const w = world($, on, { branch: '41-split-slack' })
  const why = refusal(await bash($ as never, w, BUILT))
  expect(why).toContain('<one of #41>')
  await decide($ as never, { call: 'b1', decision: 'fold', issue: 41 })
  expect(w.records().find(x => x.kind === 'decided')).toMatchObject({ decision: 'fold', issue: 41 })
})

test('a script handed a double quoted regex ending in a dollar sign the shell leaves as text runs unjudged; one handed a word the shell expands is held (#2320)', KIT, async ($, on) => {
  const w = world($, on)
  expect((await bash($ as never, w, 'python3 probe.py "^foo.*bar$"')).result).toBe('done')
  expect(w.judged().length).toBe(0)
  expect(w.records().filter(x => x.kind === 'unread')).toEqual([])
  const expanded: [string, string][] = [['python3 probe.py "$OUT/big.ts"', '$OUT/big.ts'], ["python3 probe.py x$'y'", 'x$y'], ['python3 probe.py "$(', '$(']]
  for (const [i, [c, word]] of expanded.entries()) {
    const why = refusal(await bash($ as never, w, c, {}, `b${i + 2}`))
    expect([c, why.includes('cannot be read'), why.includes(word)]).toEqual([c, true, true])
  }
  expect(w.passed).toEqual(['Bash python3 probe.py "^foo.*bar$"'])
})

test('a script handed a word whose every dollar sign the shell leaves as text is judged by the file it spells (#2402)', KIT, async ($, on) => {
  // src/big$.ts, a source file whose name holds a dollar sign, is the fastest growing large file.
  const w = world($, on)
  w.ctl.tracked = `${TRACKED}\nsrc/big$.ts`
  w.ctl.numstat = ['\x1efix: stop the crash (#3)', '900\t100\tsrc/big$.ts', '\x1eSmall change', '10\t2\tsrc/lib/slack.ts'].join('\n')
  w.ctl.lines = 'origin/main:src/big$.ts:2400\n'
  w.files[`${APP}/src/big$.ts`] = 'x'
  const why = refusal(await bash($ as never, w, 'python3 probe.py "src/big$.ts"'))
  expect(why).toContain('The area check held this Bash command, which writes src/big$.ts.')
  expect(why).not.toContain('cannot be read')
  expect(w.records().filter(x => x.kind === 'unread')).toEqual([])
  // src/big.ts$ is no source file by its name, so it runs unjudged as such.
  expect((await bash($ as never, w, 'python3 probe.py "src/big.ts$"', {}, 'b2')).result).toBe('done')
})

// #3082: `python3 -I measure.py notes.txt --md "$(git log -1 --format='%h, %cs' origin/main)"` was
// held as writing a file named by the git log output, which is only a value the script is handed.
// A word built as the command runs, handed only to scripts whose own text is read and each of whose
// writes is placed with none built on what they are handed, is no write of theirs: those writes are
// judged where they land, as for a folder handed to such a script (#2407, #2565).
const STAMP = `"$(git log -1 --format='%h, %cs' origin/main)"`
const MEASURE_PY = "import sys\nrows = open(sys.argv[1]).read().splitlines()\nprint('Measured on ' + sys.argv[3])\nprint(len(rows))\n"
const MEASURE_SH = '#!/bin/bash\nwc -l "$1"\necho "Measured on $3"\n'

test('a word built as the command runs, handed only to a script that writes nothing, runs judging no file (#3082)', KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/measure.py`] = MEASURE_PY
  w.files[`${APP}/measure.sh`] = MEASURE_SH
  expect((await bash($ as never, w, `python3 -I measure.py notes.txt --md ${STAMP} > candidates.md`)).result).toBe('done')
  expect((await bash($ as never, w, `bash measure.sh notes.txt --md ${STAMP}`, {}, 'b2')).result).toBe('done')
  expect(w.judged().length).toBe(0)
  expect(w.records().filter(x => x.kind === 'unread')).toEqual([])
  // Each pass is on record, naming the word and the script read for it (L551).
  expect(w.records().filter(x => x.kind === 'script-reads')).toMatchObject([
    { word: STAMP.slice(1, -1), script: `${APP}/measure.py`, decision: 'passed', placed: 0 },
    { word: STAMP.slice(1, -1), script: `${APP}/measure.sh`, decision: 'passed', placed: 0 },
  ])
})

// What a script handed such a word may do that keeps the command held: write a file named by what it
// is handed, or by something no word names, write a held file itself, run another script, or be no
// file that can be read.
const HANDED_HELD: [string, string, string | undefined][] = [
  ['writes the file it is handed, in python', "import sys\nopen(sys.argv[2], 'w').write('x')\n", undefined],
  ['writes the file it is handed, in bash', '#!/bin/bash\necho x > "$2"\n', undefined],
  ['writes under the folder it is handed', '#!/bin/bash\necho x > "$2/gen.ts"\n', undefined],
  ['writes a held file by its full path', `#!/bin/bash\necho x >> ${APP}/src/big.ts\n`, 'src/big.ts'],
  ['writes a file relative to wherever it is run from', '#!/bin/bash\necho x >> src/big.ts\n', undefined],
  ['runs another script', '#!/bin/bash\npython3 tools/fix.py "$2"\n', undefined],
]

test('a word built as the command runs, handed to a script that may write it or writes a held file, is still held (#3082)', KIT, async ($, on) => {
  const w = world($, on)
  const held: string[] = []
  for (const [i, [what, text, file]] of HANDED_HELD.entries()) {
    w.files[`${APP}/stamp.sh`] = text
    const run = text.startsWith('#!') ? 'bash' : 'python3'
    const why = refusal(await bash($ as never, w, `${run} stamp.sh notes.txt ${STAMP}`, {}, `b${i + 1}`))
    const ok = file === undefined ? why.includes('cannot be read') && why.includes('$(git log') : why.includes(`The area check held this Bash command, which writes ${file}.`)
    held.push(ok ? `held: one that ${what}` : `${what}: ${why}`)
  }
  expect(held).toEqual(HANDED_HELD.map(([what]) => `held: one that ${what}`))
  // A script that is not there cannot be read, so the word is still held.
  expect(refusal(await bash($ as never, w, `python3 gone.py ${STAMP}`, {}, 'b9'))).toContain('cannot be read')
})

test('a word built as the command runs is still held when the command also writes it, or the reader fails reading the script (#3082)', KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/measure.py`] = MEASURE_PY
  // The same word is also where the command writes, before or after the read only script is handed it.
  // And a word handed to the read only script and to one that writes it is held, whichever runs first.
  w.files[`${APP}/stamp.sh`] = '#!/bin/bash\necho x > "$1"\n'
  const commands = [
    `python3 measure.py ${STAMP} > ${STAMP}`,
    `echo x > ${STAMP}; python3 measure.py ${STAMP}`,
    `python3 measure.py ${STAMP} && bash stamp.sh ${STAMP}`,
    `bash stamp.sh ${STAMP} && python3 measure.py ${STAMP}`,
  ]
  for (const [i, c] of commands.entries()) {
    expect([c, refusal(await bash($ as never, w, c, {}, `b${i + 1}`)).includes('cannot be read')]).toEqual([c, true])
  }
  w.ctl.pipelineThrows = true
  expect(refusal(await bash($ as never, w, `python3 measure.py ${STAMP}`, {}, 'b9'))).toContain('cannot be read')
  expect(w.records().filter(x => x.kind === 'script-reads' && x.decision === 'passed')).toEqual([])
})

// Judging the scripts a built word is handed to failing mid way (here the session's folder, asked for
// as the last step before their writes are judged) is no pass: the word is judged as one that cannot
// be named, so the command is held (fail closed), and the one line said about it says so, never that
// the command went ahead.
test('a failure judging the scripts a built word is handed to holds the command, and says it was held (#3126)', KIT, async ($, on) => {
  const command = `python3 measure.py ${STAMP}`
  const w = world($, on)
  w.files[`${APP}/measure.py`] = MEASURE_PY
  // A clean run first, to count the times the session's folder is asked for: the last ask of the same
  // command run again is the one under test.
  expect((await bash($ as never, w, command)).result).toBe('done')
  const once = w.ctl.cwdAsked
  w.ctl.cwdThrowsOn = once * 2
  const why = refusal(await bash($ as never, w, command, {}, 'b2'))
  expect(w.ctl.cwdAsked).toBeGreaterThan(once * 2)
  expect(why).toContain('cannot be read')
  // The test engine words the failed ask itself, so the error is read back from the record.
  const error = String(w.records(ERRORS)[0]?.error)
  expect(w.records(ERRORS)[0]).toMatchObject({ kind: 'error', path: STAMP.slice(1, -1) })
  const told = w.logs.filter(l => l.includes('area check'))
  expect(told).toEqual([`The area check could not finish judging the scripts a word built as the command runs is handed to (${error}), so it judged that word as one it cannot name, which holds the command wherever a file could be held; the error is kept in ~/.claude-area-check/errors.jsonl.`])
  expect(told.join(' ')).not.toContain('went ahead')
  // Only the clean run's reading is on record: the failing one logged no pass.
  expect(w.records().filter(x => x.kind === 'script-reads').length).toBe(1)
})

// A word the reader cannot close (a `$(`, `${`, `$[` or backtick it opens and never closes) is no word
// the shell builds and hands on: the shell refuses the line, or reads on past it, so what the command
// runs is not what was read. It is outside #3082's exemption, and is held even where the only script
// it is handed reads as writing nothing.
test('a word the reader cannot close, handed only to a script that writes nothing, is still held (#3082)', KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/measure.py`] = MEASURE_PY
  const commands = [
    'python3 measure.py notes.txt "$(',
    'python3 measure.py notes.txt "$(git log -1 --format=%h"',
    'python3 measure.py notes.txt "${STAMP"',
    'python3 measure.py notes.txt "`git log -1"',
  ]
  for (const [i, c] of commands.entries()) {
    expect([c, refusal(await bash($ as never, w, c, {}, `b${i + 1}`)).includes('cannot be read')]).toEqual([c, true])
  }
  expect(w.records().filter(x => x.kind === 'script-reads')).toEqual([])
})

test('a write that cannot be read passes only where nothing could hold it: no checkout, or no fast growing file and no structural issue naming a file', KIT, async ($, on) => {
  const w = world($, on, { issues: [] })
  expect((await bash($ as never, w, "perl -pi -e 's/a/b/' /tmp/x/*.ts")).result).toBe('done')
  w.ctl.numstat = ''
  expect((await bash($ as never, w, BUILT, {}, 'b2')).result).toBe('done')
  expect(w.records().find(x => x.kind === 'unread')).toMatchObject({ word: '$OUT/big.ts', decision: 'passed' })
})

test('a decided command lets through only that command, never another sharing its 32 bit hash', KIT, async ($, on) => {
  const w = world($, on)
  const a = 'echo hi > "$OUT/a132789.ts"'
  const b = 'echo hi > "$OUT/a729192.ts"'
  expect(refusal(await bash($ as never, w, a))).toContain('cannot be read')
  await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON })
  expect((await bash($ as never, w, a, {}, 'b2')).result).toBe('done')
  expect(refusal(await bash($ as never, w, b, {}, 'b3'))).toContain('$OUT/a729192.ts')
})

test('a held command whose word is longer than the store key limit can still be decided, and then runs (#2246)', KIT, async ($, on) => {
  const w = world($, on)
  expect(refusal(await bash($ as never, w, LONG))).toContain('cannot be read')
  const d = await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON })
  expect(said(d)).toContain('Send the Bash command again, unchanged.')
  expect((await bash($ as never, w, LONG, {}, 'b2')).result).toBe('done')
  // Nothing in the store is kept under a key the store would refuse.
  expect(Object.keys(w.store).filter(k => k.length > 256)).toEqual([])
})

test('a findings note to the installed spool helper goes through with nothing judged, though its text reads like files (#2254)', KIT, async ($, on) => {
  // Each command these tests send is one WRITES records, so the shell reader suite holds it to the real reader.
  for (const c of [NOTE, COPY_NOTE, APPEND, LONG]) expect(Object.keys(WRITES)).toContain(c)
  const w = world($, on)
  expect((await bash($ as never, w, NOTE)).result).toBe('done')
  expect(w.judged().length).toBe(0)
  expect(w.records().filter(x => x.kind === 'unread')).toEqual([])
})

test('a write chained with a findings note is still judged, and a copy of the helper or another subcommand is held as before (#2254)', KIT, async ($, on) => {
  const w = world($, on)
  expect(refusal(await bash($ as never, w, `${NOTE} && sed -i '' 's/a/b/' src/lib/slack.ts`))).toContain('which writes src/lib/slack.ts')
  expect(refusal(await bash($ as never, w, `${NOTE} && echo hi > "$OUT/big.ts"`, {}, 'b2'))).toContain('$OUT/big.ts')
  // The copy is handed `.`, the checkout itself, so since #2321 it is held for the held files under it.
  // The installed helper's append reads only a spool key from `.` (#2636), so it is held at once for
  // its unreadable word.
  expect(refusal(await bash($ as never, w, COPY_NOTE, {}, 'b3'))).toContain('which writes src/big.ts.')
  expect(refusal(await bash($ as never, w, APPEND, {}, 'b4'))).toContain('$RECORD')
})

// #2142 lessons review: a write reaching a whole folder (find -exec over it, git putting a folder
// back) reaches every file under it, so each one the area check could hold there is judged.
const FIND = "find src -name '*.ts' -exec sed -i '' 's/a/b/' {} +"

test('a shell write reaching a whole folder is held once for every file under it that could be held, and goes ahead on one decision (#2920)', KIT, async ($, on) => {
  const w = world($, on)
  // The fast growing file under the folder and the file a structural issue names, in one hold.
  const why = refusal(await bash($ as never, w, FIND))
  expect(why).toContain('The area check held this Bash command, which writes src/big.ts.')
  expect(why).toContain('src reaches every file under it, and the area check also holds src/lib/slack.ts.')
  expect(why).toContain('#41 (p2, tech-debt)')
  await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON })
  expect((await bash($ as never, w, FIND, {}, 'b2')).result).toBe('done')
  expect(w.judged().map(j => j.path)).toEqual(['src/big.ts', 'src/lib/slack.ts'])
})

test('a write reaching a folder nothing could hold under runs, judging no file', KIT, async ($, on) => {
  const w = world($, on)
  expect((await bash($ as never, w, "find docs -exec sed -i '' 's/a/b/' {} +")).result).toBe('done')
  expect(w.judged().length).toBe(0)
})

test('a write reaching a folder whose files cannot be listed is held as unread, saying why', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.slowLogOnce = true
  const p = $.tool.call({ tool: 'Bash', tool_use_id: 'b1', command: FIND } as never)
  await w.clock.advance(DEADLINE_MS + 1000)
  const why = refusal((await p) as R)
  expect(why).toContain('src reaches every file under it')
  expect(why).toContain('cannot be listed')
  expect(w.records().find(x => x.kind === 'unread')).toMatchObject({ word: 'src', decision: 'held' })
})

// #2321: a folder handed to a script, or a folder a copy lands in, reaches every file under it, as a
// write marked `tree` does: mod-kit names it by its path alone, so the disk says it is a folder.
const SCRIPT_SRC = 'python3 rewrite.py src/'
// gen/f1.ts .. gen/fN.ts on the default branch, with an open structural issue naming gen/f1.ts, so
// every file in gen is one the area check could hold.
const GEN_ISSUE: Issue = { number: 50, title: 'Untangle the generator', body: 'gen/f1.ts does everything', labels: [{ name: 'tech-debt' }, { name: 'priority-p2' }] }
const genWorld = ($: unknown, on: Parameters<typeof world>[1], n: number) => {
  const w = world($, on, { issues: [...ISSUES, GEN_ISSUE] })
  w.ctl.folders.push(`${APP}/gen`)
  const gen = Array.from({ length: n }, (_, i) => `gen/f${i + 1}.ts`)
  w.ctl.tracked = [TRACKED, ...gen].join('\n')
  for (const g of gen) w.files[`${APP}/${g}`] = 'x'
  return w
}

// #2920: held once for the folder, naming every held file under it, and one decision lets it run,
// where it was held once per file, each needing its own decision and a resend.
test('a script handed a folder holding held files is held once, naming each, and goes ahead on one decision (#2321, #2920)', KIT, async ($, on) => {
  const w = world($, on)
  const why = refusal(await bash($ as never, w, SCRIPT_SRC))
  expect(why).toContain('The area check held this Bash command, which writes src/big.ts.')
  expect(why).toContain('src/ reaches every file under it, and the area check also holds src/lib/slack.ts')
  expect(why).toContain('src/lib/slack.ts has open structural issues: #41 (p2, tech-debt).')
  expect(why).toContain('One decision covers all 2 files.')
  // src/big.ts is held for growth alone, so no issue is shown for every file, and there is none to fold.
  expect(why).not.toContain('"decision": "fold"')
  expect(refusal(await decide($ as never, { call: 'b1', decision: 'fold', issue: 41 }))).toContain('not an issue shown for every file')
  expect(said(await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON }))).toContain('this work goes ahead on src/big.ts and src/lib/slack.ts')
  expect((await bash($ as never, w, SCRIPT_SRC, {}, 'b2')).result).toBe('done')
  expect(w.judged().map(j => j.path)).toEqual(['src/big.ts', 'src/lib/slack.ts'])
  // Each file is decided on record, so the pull request carries a line for each.
  expect(w.records().filter(x => x.kind === 'decided').map(x => [x.path, x.call, x.decision])).toEqual([
    ['src/big.ts', 'b1', 'proceed'],
    ['src/lib/slack.ts', 'b1', 'proceed'],
  ])
})

test('a file under a folder whose judging throws is kept in the error file, the rest are still held once (#2920), and the command is then held for the file not judged (#4469)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.existsFails.push(`${APP}/src/big.ts`)
  const why = refusal(await bash($ as never, w, SCRIPT_SRC))
  expect(why).toContain('The area check held this Bash command, which writes src/lib/slack.ts.')
  expect(why).not.toContain('also holds')
  expect(w.records(ERRORS)[0]).toMatchObject({ kind: 'error', session: 's1', path: `${APP}/src/big.ts` })
  await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON })
  // The held file is decided; the one whose judging throws still is not judged, so the command waits.
  expect(refusal(await bash($ as never, w, SCRIPT_SRC, {}, 'b2'))).toContain('The area check could not judge this Bash command (')
  expect(refusal(await bash($ as never, w, SCRIPT_SRC, {}, 'b3'))).toContain('a second time')
  await decide($ as never, { call: 'b3', decision: 'proceed', reason: REASON })
  expect((await bash($ as never, w, SCRIPT_SRC, {}, 'b4')).result).toBe('done')
  expect(w.passed.length).toBe(1)
})

test('a folder every one of whose files throws while judged holds the command, each kept in the error file (#2920, #4469)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.existsFails.push(`${APP}/src/big.ts`, `${APP}/src/lib/slack.ts`)
  expect(refusal(await bash($ as never, w, SCRIPT_SRC))).toContain('The area check could not judge this Bash command (')
  expect(w.passed).toEqual([])
  expect(w.records(ERRORS).map(x => x.path)).toEqual([`${APP}/src/big.ts`, `${APP}/src/lib/slack.ts`])
})

test('a folder whose held files all show one issue is held once and folds into it for every file (#2920)', KIT, async ($, on) => {
  const w = genWorld($, on, 2)
  const why = refusal(await bash($ as never, w, 'python3 rewrite.py gen'))
  expect(why).toContain('which writes gen/f1.ts.')
  expect(why).toContain('the area check also holds gen/f2.ts')
  expect(why).toContain('"decision": "fold", "issue": <one of #50>')
  await decide($ as never, { call: 'b1', decision: 'fold', issue: 50 })
  expect((await bash($ as never, w, 'python3 rewrite.py gen', {}, 'b2')).result).toBe('done')
  expect(w.records().filter(x => x.kind === 'decided').map(x => [x.path, x.decision, x.issue])).toEqual([
    ['gen/f1.ts', 'fold', 50],
    ['gen/f2.ts', 'fold', 50],
  ])
})

test("Dan's answer for a folder held once is recorded for each file and releases them all (#2920)", KIT, async ($, on) => {
  const w = genWorld($, on, 2)
  await bash($ as never, w, 'python3 rewrite.py gen')
  expect(said(await decide($ as never, { call: 'b1', decision: 'restructure' }))).toContain('area-check:b1')
  w.ctl.answer = 'Proceed anyway'
  const q = await askDan($ as never, 'b1')
  expect(w.asked[0]?.question.startsWith('Restructure gen/f1.ts and gen/f2.ts before this work?')).toBe(true)
  expect(said(q)).toContain('this work goes ahead on gen/f1.ts and gen/f2.ts')
  expect((await bash($ as never, w, 'python3 rewrite.py gen', {}, 'b2')).result).toBe('done')
  // His answer stands for a week for each file, under each file's own key (the SHA-256 of
  // "dan/app\ngen/f1.ts" and of "dan/app\ngen/f2.ts", measured with shasum).
  expect(w.store['question:b5fef5992ca3b5c245e605893fa529d8ee112e91ed43751b7b628737fb42877c']).toMatchObject({ state: 'answered', answer: 'Proceed anyway', issues: [50] })
  expect(w.store['question:bfe7343bf8d7a5f740ca51682428de85d5c3e5a2e95be13ea47c5ef3f0edecaa']).toMatchObject({ state: 'answered', answer: 'Proceed anyway', issues: [50] })
  expect(w.records().filter(x => x.kind === 'decided').map(x => [x.path, x.by])).toEqual([
    ['gen/f1.ts', 'dan'],
    ['gen/f2.ts', 'dan'],
  ])
})

test('a script handed a folder holding no held file, or a folder not on the disk, runs judging no file (#2321)', KIT, async ($, on) => {
  const w = world($, on)
  expect((await bash($ as never, w, 'python3 rewrite.py docs')).result).toBe('done')
  expect((await bash($ as never, w, 'python3 rewrite.py gen', {}, 'b2')).result).toBe('done')
  expect(w.judged().length).toBe(0)
  expect(w.records().filter(x => x.kind === 'unread')).toEqual([])
})

test('a recursive copy into a folder holding a held file is held, naming the file: rsync, and cp -R into dir/. (#2321)', KIT, async ($, on) => {
  const w = world($, on)
  expect(refusal(await bash($ as never, w, 'rsync -a lib/ src/'))).toContain('which writes src/big.ts.')
  expect(refusal(await bash($ as never, w, 'cp -R lib/. src/', {}, 'b2'))).toContain('which writes src/big.ts.')
})

test('a ditto into a folder holding a held file is held, naming the file, though the slash reads like cp (#2396)', KIT, async ($, on) => {
  const w = world($, on)
  // Read like cp it would write src/gen, which is not there, so nothing held would be judged.
  expect(refusal(await bash($ as never, w, 'ditto gen/ src/'))).toMatch(/which writes src\/(big|lib\/slack)\.ts\./)
})

test('a script handed a folder whose files cannot be listed is held as unread, saying why (#2321)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.slowLogOnce = true
  const p = $.tool.call({ tool: 'Bash', tool_use_id: 'b1', command: SCRIPT_SRC } as never)
  await w.clock.advance(DEADLINE_MS + 1000)
  const why = refusal((await p) as R)
  expect(why).toContain('src/ reaches every file under it')
  expect(why).toContain('cannot be listed')
  expect(w.records().find(x => x.kind === 'unread')).toMatchObject({ word: 'src/', decision: 'held' })
})

test('a script handed a path whose kind cannot be read is held as unread, since it may be a folder (#2321)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.statFails.push(`${APP}/src/locked`)
  const why = refusal(await bash($ as never, w, 'python3 rewrite.py src/locked'))
  expect(why).toContain('src/locked may be a folder')
  expect(why).toContain('permission denied')
  expect(w.records().find(x => x.kind === 'unread')).toMatchObject({ word: 'src/locked', decision: 'held' })
})

// #2407 lessons review: a link to a folder holds the files of the folder it leads to, and a path whose
// existence cannot be asked about may be a folder, so each is held as the folder or as unread.
test('a script handed a link to a folder holding a held file is held, naming the file under the folder it leads to', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.links[`${APP}/srclink`] = `${APP}/src`
  expect(refusal(await bash($ as never, w, 'python3 rewrite.py srclink'))).toContain('which writes src/big.ts.')
})

test('a script handed a path whose existence cannot be asked about is held as unread, since it may be a folder', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.existsFails.push(`${APP}/src/locked`)
  const why = refusal(await bash($ as never, w, 'python3 rewrite.py src/locked'))
  expect(why).toContain('src/locked may be a folder')
  expect(why).toContain('permission denied')
})

test('a folder holding 25 files that could be held has each judged one by one, naming the file (#2321)', KIT, async ($, on) => {
  const w = genWorld($, on, 25)
  expect(refusal(await bash($ as never, w, 'python3 rewrite.py gen'))).toContain('which writes gen/f1.ts.')
  expect(w.records().filter(x => x.kind === 'unread')).toEqual([])
})

test('a folder holding 26 files that could be held is held whole as unread, judging none one by one, and runs once decided (#2321)', KIT, async ($, on) => {
  const w = genWorld($, on, 26)
  const why = refusal(await bash($ as never, w, 'python3 rewrite.py gen'))
  expect(why).toContain('gen reaches every file under it, and 26 files under it could be held, more than the 25 the area check judges one by one')
  expect(why).toContain('gen/f1.ts')
  expect(w.judged().length).toBe(0)
  expect(w.records().find(x => x.kind === 'unread')).toMatchObject({ word: 'gen', decision: 'held' })
  await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON })
  expect((await bash($ as never, w, 'python3 rewrite.py gen', {}, 'b2')).result).toBe('done')
})

// #2407: a folder handed to a script is held only when the script can write there. Its file is read,
// and mod-kit's one reader of what a command writes reads it as the program its interpreter runs;
// a script that cannot be read, or that writes anything at all, is held as #2321 holds it.
const SCAN = 'for f in "$1"/*.ts; do\n  grep -n TODO "$f" 2>/dev/null\ndone\nwc -l "$1"/*.ts | sort -n\ncommand -v git >/dev/null 2>&1\n'

test('a read only scan handed a folder holding held files runs judging no file, run by bash or directly (#2407)', KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/scan.sh`] = `#!/usr/bin/env bash\n${SCAN}`
  expect((await bash($ as never, w, 'bash scan.sh src/')).result).toBe('done')
  expect((await bash($ as never, w, './scan.sh src/', {}, 'b2')).result).toBe('done')
  expect(w.judged().length).toBe(0)
  expect(w.records().filter(x => x.kind === 'unread')).toEqual([])
  // Each pass is on record, so a reading that lets everything through shows in the log (L551).
  expect(w.records().filter(x => x.kind === 'script-reads')).toMatchObject([
    { word: 'src/', script: `${APP}/scan.sh`, decision: 'passed' },
    { word: 'src/', script: `${APP}/scan.sh`, decision: 'passed' },
  ])
})

test("a read only scan is still held when mod-kit's reader fails while reading the script, never passed (#2407)", KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/scan.sh`] = SCAN
  w.ctl.pipelineThrows = true
  expect(refusal(await bash($ as never, w, 'bash scan.sh src/'))).toContain('which writes src/big.ts.')
  expect(w.records().filter(x => x.kind === 'script-reads')).toEqual([])
})

test('a script that writes into the folder it is handed, or runs another script, is still held, naming the file (#2407)', KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/rewrite.sh`] = `#!/bin/bash\n${SCAN}sed -i '' 's/a/b/' "$1"/*.ts\n`
  w.files[`${APP}/wrap.sh`] = `${SCAN}python3 tools/fix.py "$1"\n`
  expect(refusal(await bash($ as never, w, 'bash rewrite.sh src/'))).toContain('The area check held this Bash command, which writes src/big.ts.')
  expect(refusal(await bash($ as never, w, 'bash wrap.sh src/', {}, 'b2'))).toContain('The area check held this Bash command, which writes src/big.ts.')
})

test('a folder handed to a read only scan and to a script that may write there is held, whichever runs first (#2426 lessons review)', KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/scan.sh`] = SCAN
  w.files[`${APP}/rewrite.sh`] = `${SCAN}sed -i '' 's/a/b/' "$1"/*.ts\n`
  // rewrite.py is not there, so what it writes cannot be read; rewrite.sh writes into the folder.
  const commands = ['bash scan.sh src/ && python3 rewrite.py src/', 'python3 rewrite.py src/ && bash scan.sh src/', 'bash scan.sh src/ && bash rewrite.sh src/', 'bash rewrite.sh src/ && bash scan.sh src/']
  const held: string[] = []
  for (const [i, command] of commands.entries()) {
    const r = await bash($ as never, w, command, {}, `b${i + 1}`)
    held.push(r.result === 'done' ? `${command}: ran` : `${command}: ${refusal(r).includes('which writes src/big.ts.') ? 'held' : refusal(r)}`)
  }
  expect(held).toEqual(commands.map(c => `${c}: held`))
  expect(w.records().filter(x => x.kind === 'script-reads')).toEqual([])
})

test('a folder handed twice to the same read only scan runs judging no file, its one script passed on record (#2426 lessons review)', KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/scan.sh`] = SCAN
  expect((await bash($ as never, w, 'bash scan.sh src/ && bash scan.sh ./src')).result).toBe('done')
  expect(w.judged().length).toBe(0)
  expect(w.records().filter(x => x.kind === 'script-reads')).toMatchObject([{ word: 'src/', script: `${APP}/scan.sh`, decision: 'passed' }])
})

test('a script handed a folder that cannot be read, is not there, or runs under an interpreter mod-kit does not read is still held (#2407)', KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/locked.sh`] = SCAN
  w.ctl.unreadableFiles.push(`${APP}/locked.sh`)
  w.files[`${APP}/odd.sh`] = `#!/usr/bin/env frob\n${SCAN}`
  expect(refusal(await bash($ as never, w, 'bash locked.sh src/'))).toContain('which writes src/big.ts.')
  expect(refusal(await bash($ as never, w, './odd.sh src/', {}, 'b2'))).toContain('which writes src/big.ts.')
  expect(refusal(await bash($ as never, w, SCRIPT_SRC, {}, 'b3'))).toContain('which writes src/big.ts.')
})

// #2527, Dan's decision (2026-11-09): `bash tools/check-mods.sh <payload/mods>` copies into a folder it
// makes with mktemp and runs an inline perl program, so its own text writes, and a folder it is handed
// stays held for the held files under it, as #2321 holds any script's. Since #2565 a write is placed
// where it can be, and since #3022 a plain name in a folder made with bare mktemp is placed there, in
// no file of the checkout. This check is still held: its copy's name holds a command's output
// (`$scratch/$(basename "$d")`), and its inline perl program names no file it writes. The script
// itself, in this repository's own checkouts, is let through by name since Dan's later decision
// (2026-11-16, named.ts, named.test.ts); a script like it, as here, is read and held as before.
const CHECK ='scratch="$(mktemp -d)"\nfor d in "$1"/*/; do\n  checked="$scratch/$(basename "$d")"\n  cp -RH "$d" "$checked"\n  perl -MFile::Copy -e \'copy($ARGV[0], $ARGV[1])\' "$d/x" "$checked/x"\ndone\n'

test('a check like check-mods.sh handed a folder holding a held file is held, naming the file (#2527)', KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/check.sh`] = `#!/bin/bash\n${CHECK}`
  expect(refusal(await bash($ as never, w, 'bash check.sh src/'))).toContain('The area check held this Bash command, which writes src/big.ts.')
  expect(w.records().filter(x => x.kind === 'script-reads')).toEqual([])
})

// #3022, Dan's decision (2026-11-15): a checker handed a folder is read with mod-kit's one reader of
// what a script's own variables hold, which the design round guard kept until then. A copy into a
// folder the script made with bare mktemp lands in no file of the checkout; a library sourced through
// the variable holding the script's own folder is read as part of the script; and the cd inside that
// idiom, which runs in a shell of its own, moves nothing, so a name built on what the script is handed
// is still placed. Everything else is held as before (fail closed).
const OWN = 'HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"\n'
const NOTE_LIB = "note() {\n  printf '%s\\n' \"$*\" >&2\n}\n"
const CHECKER = `#!/bin/bash\nset -u\n${OWN}source "$HERE/lib/note.sh"\nscratch="$(mktemp -d)"\ntrap 'rm -rf "$scratch"' EXIT\nfor d in "$1"/*/; do\n  cp -RH "$d" "$scratch/copy"\n  note "checked $d"\ndone\n`
const HELD_BIG = 'The area check held this Bash command, which writes src/big.ts.'

test('a checker copying what it is handed into a folder it made with mktemp, with a library sourced beside itself, runs (#3022)', KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/tools/lib/note.sh`] = NOTE_LIB
  w.files[`${APP}/tools/check.sh`] = CHECKER
  expect((await bash($ as never, w, 'bash tools/check.sh src/')).result).toBe('done')
  w.files[`${APP}/tools/check.sh`] = 'scratch="$(mktemp -d)"\ncp -RH "$1" "$scratch/copy"\n'
  expect((await bash($ as never, w, 'bash tools/check.sh src/', {}, 'b2')).result).toBe('done')
  // Every reading is in the log with what it placed, so one that lets everything through shows (L551).
  expect(w.records().filter(x => x.kind === 'script-reads')).toMatchObject([
    { word: 'src/', script: `${APP}/tools/check.sh`, decision: 'passed', placed: 0 },
    { word: 'src/', script: `${APP}/tools/check.sh`, decision: 'passed', placed: 0 },
  ])
})

test("the cd inside a script's own folder idiom moves nothing, so a name built on what it is handed is placed (#3022)", KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/tools/gen.sh`] = `${OWN}cp "$HERE/template.txt" "$1/gen.ts"\n`
  expect((await bash($ as never, w, 'bash tools/gen.sh src/')).result).toBe('done')
  expect(w.records().filter(x => x.kind === 'script-reads')).toMatchObject([{ word: 'src/', decision: 'passed', placed: 1 }])
  w.files[`${APP}/tools/gen.sh`] = `${OWN}cp "$HERE/template.txt" "$1/big.ts"\n`
  expect(refusal(await bash($ as never, w, 'bash tools/gen.sh src/', {}, 'b2'))).toContain(HELD_BIG)
})

// Each one step away from the checker that runs, and still held for the fast growing file under the
// folder: a write that really lands there, and every write or library whose place cannot be told.
const MADE = 'scratch="$(mktemp -d)"\n'
const STILL_HELD: [string, string, Record<string, string>?][] = [
  ['copies into a folder it made and also appends to the held file', `${MADE}cp -RH "$1" "$scratch/copy"\necho x >> "$1/big.ts"\n`],
  ['also gives its folder variable what it is handed', `${MADE}scratch="$1"\ncp x.ts "$scratch/big.ts"\n`],
  ['makes its folder inside what it is handed', 'scratch="$(mktemp -d "$1/x.XXXXXX")"\ncp -RH "$1" "$scratch/copy"\n'],
  ['makes its folder by a template under TMPDIR', 'scratch="$(mktemp -d "${TMPDIR:-/tmp}/check.XXXXXX")"\ncp -RH "$1" "$scratch/copy"\n'],
  ['climbs out of the folder it made', `${MADE}cp x.ts "$scratch/../big.ts"\n`],
  ["names its copy by a command's output", `${MADE}cp -RH "$1" "$scratch/$(basename "$1")"\n`],
  ['sources a library that writes the held file', `${OWN}source "$HERE/lib/writes.sh"\n`, { 'lib/writes.sh': 'echo x > "$1/big.ts"\n' }],
  ['sources a library that gives its folder variable what it is handed', `${OWN}${MADE}source "$HERE/lib/sets.sh"\ncp x.ts "$scratch/big.ts"\n`, { 'lib/sets.sh': 'scratch="$1"\n' }],
  ['sources a library that sources one that is not there', `${OWN}source "$HERE/lib/more.sh"\n${MADE}cp -RH "$1" "$scratch/copy"\n`, { 'lib/more.sh': `${OWN}source "$HERE/gone.sh"\n` }],
  ['sources a library that is not there', `${OWN}source "$HERE/lib/gone.sh"\n${MADE}cp -RH "$1" "$scratch/copy"\n`],
  ['sources a library through a variable that is not its own folder', `LIB="$1"\nsource "$LIB/lib.sh"\n${MADE}cp -RH "$1" "$scratch/copy"\n`],
  ['sources a library by a name relative to wherever it is run', `source lib/note.sh\n${MADE}cp -RH "$1" "$scratch/copy"\n`, { 'lib/note.sh': NOTE_LIB }],
  ['hands the library it sources its own words', `${OWN}source "$HERE/lib/note.sh" "$1"\n${MADE}cp -RH "$1" "$scratch/copy"\n`, { 'lib/note.sh': NOTE_LIB }],
  ['moves to its own folder and writes under what it is handed', 'cd "$(dirname "${BASH_SOURCE[0]}")"\necho x > "$1/gen.ts"\n'],
  ["writes under what it is handed after the cd, inside the idiom's own shell", 'x="$(cd "$(dirname "${BASH_SOURCE[0]}")" && echo x > "$1/gen.ts")"\n'],
  ['finds its own folder and moves to another before writing under what it is handed', `${OWN}cd lib\necho x > "$1/gen.ts"\n`],
  ['runs a command a value names beside its copies', `${MADE}cp -RH "$1" "$scratch/copy"\n"$TOOL" check "$1"\n`],
]

test('a checker one step from the readable one is still held for the held file under what it is handed (#3022)', KIT, async ($, on) => {
  const w = world($, on)
  const held: string[] = []
  for (const [i, [what, text, libs]] of STILL_HELD.entries()) {
    for (const k of Object.keys(w.files)) if (k.startsWith(`${APP}/tools/`)) delete w.files[k]
    w.files[`${APP}/tools/check.sh`] = text
    for (const [name, lib] of Object.entries(libs ?? {})) w.files[`${APP}/tools/${name}`] = lib
    const r = await bash($ as never, w, 'bash tools/check.sh src/', {}, `b${i + 1}`)
    held.push(r.result === 'done' ? `ran: a checker that ${what}` : refusal(r).includes(HELD_BIG) ? `held: a checker that ${what}` : refusal(r))
  }
  expect(held).toEqual(STILL_HELD.map(([what]) => `held: a checker that ${what}`))
})

// #2565: a script handed a folder is judged for the files its own writes can reach there, not every
// file under the folder. A name built on what it is handed ("$1/gen.ts") lands under the folder, and a
// full path lands where it says; each is judged in the folder's place, as that write typed in the
// command would be. src/ holds two held files, big.ts (growth) and lib/slack.ts (an open issue).
test('a script handed a folder whose writes reach only some files there is held only for those (#2565)', KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/rewrite.sh`] = `#!/bin/bash\n${SCAN}echo x > "$1/gen.ts"\ncp "$1/big.ts" /tmp/big.ts.bak\n`
  expect((await bash($ as never, w, 'bash rewrite.sh src/')).result).toBe('done')
  expect(w.records().filter(x => x.kind === 'script-reads')).toMatchObject([{ word: 'src/', script: `${APP}/rewrite.sh`, decision: 'passed', placed: 2 }])
  w.files[`${APP}/rewrite.sh`] = `${SCAN}sed -i '' 's/a/b/' "\${1}/lib/slack.ts"\n`
  const why = refusal(await bash($ as never, w, 'bash rewrite.sh src/', {}, 'b2'))
  expect(why).toContain('The area check held this Bash command, which writes src/lib/slack.ts.')
  expect(why).not.toContain('big.ts')
})

// A write whose place cannot be told reaches the whole folder (fail closed), as #2321 judges it.
const UNPLACED: [string, string][] = [
  ['writes through a value it set from what it is handed', 'd="$1"\necho x > "$d/gen.ts"\n'],
  ['writes a name relative to wherever it is run', 'echo x > gen.ts\n'],
  ['moves into the folder it is handed and writes there', 'cd "$1"\necho x > gen.ts\n'],
  ['writes what a function of its own is handed', 'w() {\n  echo x > "$1/gen.ts"\n}\nw "$1/lib"\n'],
  ['gives what it is handed new values and writes there', 'set -- "$OTHER"\necho x > "$1/gen.ts"\n'],
  ['writes under what it is handed or a default', 'echo x > "${1:-.}/gen.ts"\n'],
  ['moves to another folder and writes under what it is handed', 'cd lib\necho x > "$1/gen.ts"\n'],
  ['climbs out of a pattern under what it is handed', `sed -i '' 's/a/b/' "$1"/lib/*/../../big.ts\n`],
  ['edits by patterns in two folders under what it is handed, more than are judged one by one', `sed -i '' 's/a/b/' "$1"/lib/*.ts "$1"/pay/*.ts\n`],
  // Until #3022 a copy into a folder the script made with mktemp stood here; it is placed now, in
  // no file of the checkout, and one made any other way is held in STILL_HELD above.
  ['copies into a folder it made by a template', 'scratch="$(mktemp -d /tmp/x.XXXXXX)"\ncp -RH "$1" "$scratch/copy"\n'],
]

test('a script whose writes cannot be placed is still held for every file under the folder it is handed (#2565)', KIT, async ($, on) => {
  const w = world($, on)
  const held: string[] = []
  for (const [i, [what, text]] of UNPLACED.entries()) {
    w.files[`${APP}/rewrite.sh`] = text
    const r = await bash($ as never, w, 'bash rewrite.sh src/', {}, `b${i + 1}`)
    held.push(r.result === 'done' ? `ran: a script that ${what}` : refusal(r).includes('The area check held this Bash command, which writes src/big.ts.') ? `held: a script that ${what}` : refusal(r))
  }
  expect(held).toEqual(UNPLACED.map(([what]) => `held: a script that ${what}`))
  expect(w.records().filter(x => x.kind === 'script-reads')).toEqual([])
})

// A script that really writes a held file, under what it is handed, by its full path, from a trap or
// by a pattern under the folder, is held naming that file.
const WRITES_HELD: [string, string, string][] = [
  ['writes the held file under what it is handed', 'echo x > "$1/big.ts"\n', 'src/big.ts'],
  ['edits the held file by its full path', `sed -i '' 's/a/b/' ${APP}/src/big.ts\n`, 'src/big.ts'],
  ['writes the held file from a trap', `trap 'echo x > "$1/big.ts"' EXIT\n`, 'src/big.ts'],
  ['edits files a pattern matches in a folder under what it is handed', `sed -i '' 's/a/b/' "$1"/lib/*.ts\n`, 'src/lib/slack.ts'],
]

test('a script that really writes a held file is still held, naming that file (#2565)', KIT, async ($, on) => {
  const w = world($, on)
  const held: string[] = []
  for (const [i, [what, text, file]] of WRITES_HELD.entries()) {
    w.files[`${APP}/rewrite.sh`] = text
    const r = await bash($ as never, w, 'bash rewrite.sh src/', {}, `b${i + 1}`)
    held.push(r.result === 'done' ? `ran: a script that ${what}` : refusal(r).includes(`The area check held this Bash command, which writes ${file}.`) ? `held: a script that ${what}` : refusal(r))
  }
  expect(held).toEqual(WRITES_HELD.map(([what]) => `held: a script that ${what}`))
})

// #2527: `for t in "*push*" gate; do bash probe.sh --like "$t"; done`, a read only probe over search
// terms, was held as writing "$t": mod-kit left a loop over a quoted pattern as written. It now hands
// the script each term as its characters, judged as the one file they name (#2255); a loop whose
// words cannot be read is still held, since the files they name cannot be.
test('a loop handing a script quoted search terms runs; one whose words cannot be read is still held (#2527)', KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/check.sh`] = CHECK
  expect((await bash($ as never, w, `for t in "*push*" 'gate'; do bash check.sh --like "$t"; done`)).result).toBe('done')
  expect((await bash($ as never, w, 'for t in "a" "b"; do bash check.sh --like "$t"; done', {}, 'b2')).result).toBe('done')
  const why = refusal(await bash($ as never, w, 'for t in $(cat list); do bash check.sh "$t"; done', {}, 'b3'))
  expect(why).toContain('$t')
  expect(w.records().find(x => x.kind === 'unread')).toMatchObject({ word: '$t', decision: 'held' })
})

// #2619: writes a script makes through text mod-kit's reader gives no write for. Each of these, read
// through the real reader on 2026-11-10, came back as a script writing nothing, so the folder it was
// handed went unjudged and the command ran. Each is a write that cannot be followed, so the folder
// stays held for the files under it (fail closed).
const sed = `sed -i '' 's/a/b/' "$1"/*.ts`
const UNREAD_WRITES: [string, string][] = [
  ['runs text it builds through eval', 'eval "$FIX"\n'],
  ['runs text it builds through eval named as a builtin', 'builtin eval "$FIX"\n'],
  ['runs text it builds through bash -c', 'bash -c "$FIX"\n'],
  ['pipes text it builds into bash', 'echo "$FIX" | bash\n'],
  ['runs a program named by a value', '"$TOOL" --write "$1"\n'],
  ['runs a program named by a value inside an if', 'if "$TOOL" --write "$1"; then echo ok; fi\n'],
  ['runs a program named by what a command prints', '$(command -v fixer) "$1"\n'],
  ['runs the arguments it is handed as a command', '"$@"\n'],
  ['runs a program named by a value in two subshells', '( ( "$TOOL" --write "$1" ); ( echo done ) )\n'],
  ['writes from a trap', 'trap \'echo x > "$1/big.ts"\' EXIT\n'],
  ['edits from a trap', `trap '${sed.replace(/'/g, '"')}' EXIT\n`],
  ['edits from a trap set after --', `trap -- '${sed.replace(/'/g, '"')}' EXIT INT\n`],
  ['runs text it builds from a trap', 'trap \'eval "$FIX"\' EXIT\n'],
  ['sets a writing trap from a trap', 'trap \'trap "echo x > $1/big.ts" EXIT\' INT\n'],
  ['writes through an alias', `alias fix="sed -i '' 's/a/b/'"\nfix "$1"/*.ts\n`],
  ['writes in a function defined on one line', `w(){ ${sed}; }\nw "$1"\n`],
  ['writes in a function defined on one line, spaced', `w() { ${sed}; }\nw "$1"\n`],
  ['writes in a function defined on one line with the function word', `function w { ${sed}; }\nw "$1"\n`],
  ['writes in a function defined on one line with the function word and parentheses', `function w() { ${sed}; }\nw "$1"\n`],
  ['writes in a function defined on one line whose body is a subshell', `w()( ${sed} )\nw "$1"\n`],
  ['writes in a function defined on one line inside an if', `if true; then w(){ ${sed}; }; fi\nw "$1"\n`],
]

test('a script whose write goes through eval, bash -c, a program named by a value, a trap, an alias or a one line function is held for the files under the folder (#2619)', KIT, async ($, on) => {
  const w = world($, on)
  const held: string[] = []
  for (const [i, [what, text]] of UNREAD_WRITES.entries()) {
    w.files[`${APP}/check.sh`] = text
    const r = await bash($ as never, w, 'bash check.sh src/', {}, `b${i + 1}`)
    held.push(r.result === 'done' ? `ran: a script that ${what}` : refusal(r).includes('The area check held this Bash command, which writes src/big.ts.') ? `held: a script that ${what}` : refusal(r))
  }
  expect(held).toEqual(UNREAD_WRITES.map(([what]) => `held: a script that ${what}`))
  // A trap writing "$1/big.ts" is placed since #2565, held for that one file, and on record as held.
  expect(w.records().filter(x => x.kind === 'script-reads' && x.decision !== 'held')).toEqual([])
})

// The controls (#2619): none of these writes a file, so each still runs with nothing judged. A value
// in an argument, an assignment or arithmetic names no command; a trap that only removes, stops or
// runs a function the script defines writes nothing; a one line function that only reads is read.
const STILL_READ_ONLY: [string, string][] = [
  ['writes nothing at all', 'set -euo pipefail\necho "checking $1"\nexit 0\n'],
  ['only reads, with a value in an argument', 'grep -n "$PATTERN" "$1"/*.ts\n'],
  ['only reads in a function defined on one line', 'count() { grep -c TODO "$1"; }\nfunction total { wc -l "$1"; }\ncount "$1"/a.ts\ntotal "$1"/a.ts\n'],
  ['sets a trap that removes its temp file, stops, or runs its own function', 'tmp=x\ncleanup() {\n  rm -rf "$tmp"\n}\ntrap cleanup EXIT\ntrap \'rm -f "$tmp"; exit 130\' INT\ntrap - TERM\ntrap \'\' HUP\ntrap -p\ngrep -rn TODO "$1"\n'],
  ['sets array elements and appends by value', 'declare -A seen\nfor f in "$1"/*.ts; do\n  seen[$f]=1\n  list+=("$f")\n  total+=" $f"\ndone\necho "${#list[@]}"\n'],
  ['compares values in arithmetic', 'if (( $# < 1 )); then echo usage; exit 1; fi\n(( ${#list[@]} == 0 || $# < 2 )) && exit 0\n(( n += $step ))\n'],
  ['lists its aliases', 'alias\ngrep -rn TODO "$1"\n'],
]

test('a script that writes nothing still runs judging no file, though it holds a value, a quiet trap, arithmetic or a one line function (#2619)', KIT, async ($, on) => {
  const w = world($, on)
  const ran: string[] = []
  for (const [i, [what, text]] of STILL_READ_ONLY.entries()) {
    w.files[`${APP}/check.sh`] = text
    const r = await bash($ as never, w, 'bash check.sh src/', {}, `b${i + 1}`)
    ran.push(r.result === 'done' ? `ran: a script that ${what}` : `held: a script that ${what}: ${refusal(r)}`)
  }
  expect(ran).toEqual(STILL_READ_ONLY.map(([what]) => `ran: a script that ${what}`))
  expect(w.judged().length).toBe(0)
  expect(w.records().filter(x => x.kind === 'script-reads').map(x => x.decision)).toEqual(STILL_READ_ONLY.map(() => 'passed'))
})

// #2920: a node script handed project folders it only reads, its output redirected into a notes folder,
// that loads the module it is handed by a computed name (`await import(rulesPath)`), as the #2792
// builder's count did on 2026-11-13 (21:27 ET, 02:27 UTC the next day in the area check's log). Its own text writes nothing, as a script importing a local module
// by a fixed name reads, so the folder it is handed is read, not written. The same script whose text
// also writes, runs a process or runs code it builds is still held for the files under the folder.
const MEASURE = 'node measure.mjs lib/rules.ts src/ > /tmp/notes/out.txt'
const LOADS = "import { readFileSync, readdirSync } from 'node:fs'\nconst [rulesPath, ...roots] = process.argv.slice(2)\nconst rules = await import(rulesPath)\nfor (const r of roots) for (const n of readdirSync(r)) console.log(rules.count(readFileSync(`${r}/${n}`, 'utf8')))\n"

test('a node script that only reads the folder it is handed, loading a module by a computed name, runs judging no file (#2920)', KIT, async ($, on) => {
  const w = world($, on)
  w.files[`${APP}/measure.mjs`] = LOADS
  expect((await bash($ as never, w, MEASURE)).result).toBe('done')
  expect(w.judged().length).toBe(0)
  expect(w.records().filter(x => x.kind === 'script-reads')).toMatchObject([{ word: 'src/', script: `${APP}/measure.mjs`, decision: 'passed', placed: 0 }])
})

const LOADS_AND: [string, string][] = [
  ['writes a file', "import { writeFileSync } from 'node:fs'\nwriteFileSync(`${process.argv[3]}/gen.ts`, 'x')\n"],
  ['runs a process', "import { execFileSync } from 'node:child_process'\nexecFileSync('git', ['-C', process.argv[3], 'ls-files'])\n"],
  ['runs code it builds', 'eval(process.argv[4])\n'],
]

test('a node script loading a module by a computed name that also writes, runs a process or builds code is still held (#2920)', KIT, async ($, on) => {
  const w = world($, on)
  const held: string[] = []
  for (const [i, [what, extra]] of LOADS_AND.entries()) {
    w.files[`${APP}/measure.mjs`] = `${extra}${LOADS}`
    const r = await bash($ as never, w, MEASURE, {}, `b${i + 1}`)
    held.push(r.result === 'done' ? `ran: one that ${what}` : refusal(r).includes('The area check held this Bash command, which writes src/big.ts.') ? `held: one that ${what}` : refusal(r))
  }
  expect(held).toEqual(LOADS_AND.map(([what]) => `held: one that ${what}`))
  expect(w.records().filter(x => x.kind === 'script-reads')).toEqual([])
})

// #2619: the one line function form was a gap in mod-kit's reader itself, so a write typed in a
// command went unjudged too.
test('a typed command writing a held file inside a function defined on one line is held, naming the file (#2619)', KIT, async ($, on) => {
  const w = world($, on)
  expect(refusal(await bash($ as never, w, "f(){ sed -i '' 's/a/b/' src/big.ts; }; f"))).toContain('The area check held this Bash command, which writes src/big.ts.')
  expect(refusal(await bash($ as never, w, "function f { sed -i '' 's/a/b/' src/big.ts; }; f", {}, 'b2'))).toContain('The area check held this Bash command, which writes src/big.ts.')
})

// #2373: a write marked as reaching a whole folder (find with exec, git putting a folder back) is
// bounded the same way, so a folder like payload/hooks cannot outrun the hook's 10 second budget.
const FIND_GEN = "find gen -exec sed -i '' 's/a/b/' {} +"

test('a write reaching a folder holding 25 files that could be held has each judged one by one, naming the file (#2373)', KIT, async ($, on) => {
  const w = genWorld($, on, 25)
  expect(refusal(await bash($ as never, w, FIND_GEN))).toContain('which writes gen/f1.ts.')
  expect(w.records().filter(x => x.kind === 'unread')).toEqual([])
})

test('a write reaching a folder holding 26 files that could be held is held whole as unread, judging none one by one, and runs once decided (#2373)', KIT, async ($, on) => {
  const w = genWorld($, on, 26)
  const why = refusal(await bash($ as never, w, FIND_GEN))
  expect(why).toContain('gen reaches every file under it, and 26 files under it could be held, more than the 25 the area check judges one by one')
  expect(why).toContain('gen/f1.ts')
  expect(w.judged().length).toBe(0)
  expect(w.records().find(x => x.kind === 'unread')).toMatchObject({ word: 'gen', decision: 'held' })
  await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON })
  expect((await bash($ as never, w, FIND_GEN, {}, 'b2')).result).toBe('done')
})

// The size the bound exists for: a folder like payload/hooks, where an unbounded walk starts two git
// processes for each file it judges and passes. The world's stubbed tracked list stands in for git,
// so the fixture costs no real walk; the cost is counted as the git processes the check starts,
// which is what spends the hook's budget, and stays the same however many files the folder holds.
test('a write reaching a folder of 2000 files that could be held is held whole without judging them, starting no git process per file (#2373)', KIT, async ($, on) => {
  const n = 2000
  const w = genWorld($, on, n)
  const why = refusal(await bash($ as never, w, FIND_GEN))
  expect(why).toContain(`gen reaches every file under it, and ${n} files under it could be held, more than the 25 the area check judges one by one`)
  expect(w.judged().length).toBe(0)
  expect(w.ran.filter(l => l.includes(' remote get-url ')).length).toBeLessThan(5)
})

test("a subagent's shell write is held for itself, where its loop is known", KIT, async ($, on) => {
  const w = world($, on)
  expect(refusal(await bash($ as never, w, SED, { agentId: 'a1' }))).toContain('hands the question to the main session')
  expect(w.judged()[0]).toMatchObject({ agent: 'a1', decision: 'held', path: 'src/lib/slack.ts' })
})

test('a reader that fails holds the command, kept in the error file and said once; failing again, the command can be decided, and another command counts for itself (#4469)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.writesThrows = true
  expect(refusal(await bash($ as never, w, SED))).toBe('The area check could not judge this Bash command (the command could not be read), so it is held: nothing was decided about it. Send it again, unchanged, and the check judges it then.')
  expect(w.passed).toEqual([])
  expect(w.records(ERRORS)[0]).toMatchObject({ kind: 'error', session: 's1', error: 'the command could not be read' })
  expect(w.logs.filter(l => l.includes('area check'))).toEqual(["The area check could not read what a shell command writes (the command could not be read), so it held the command; the error is kept in ~/.claude-area-check/errors.jsonl."])
  expect(refusal(await bash($ as never, w, 'npm test', {}, 'n1'))).toContain('so it is held: nothing was decided about it')
  expect(refusal(await bash($ as never, w, SED, {}, 'b2'))).toContain('The area check could not judge this Bash command a second time')
  expect((await decide($ as never, { call: 'b2', decision: 'proceed', reason: REASON })).result).toBe('Recorded: this Bash command goes ahead once without being judged. Send it again, unchanged.')
  expect((await bash($ as never, w, SED, {}, 'b3')).result).toBe('done')
  expect(w.passed).toEqual([`Bash ${SED}`])
  // The command is on record by its hash, never its words, which can carry a secret.
  expect(unjudgedIn(w)).toEqual([expect.objectContaining({ kind: 'unjudged', path: '/w/app', why: 'the command could not be read', decision: 'proceed', reason: REASON, commandKey: expect.stringMatching(/^shell:[0-9a-f]{64}$/) })])
  expect(JSON.stringify(unjudgedIn(w))).not.toContain(SED)
})

// #2636: the end of turn review's clear line names the project folder only as the project whose spool
// key the installed helper reads, and writes under ~/.claude-issue-spool. It was held once per large
// file under that folder, each proceed claiming only the file it named, so the next send named the next.
const CLEAR = `bash ~/.claude/hooks/lib/issue-spool.sh clear /w/app ${'/Users'}/dan/.claude/projects/app/s1.jsonl /tmp/review.s1.manifest`

test('the spool clear line goes through with nothing judged, its folder only the project whose key the helper reads (#2636)', KIT, async ($, on) => {
  const w = world($, on)
  expect((await bash($ as never, w, CLEAR)).result).toBe('done')
  expect(w.judged().length).toBe(0)
  expect(w.records().filter(x => x.kind === 'unread')).toEqual([])
})

test('a real write chained with the clear line is held, and a copy of the helper or a subcommand handed no project folder is judged as before (#2636)', KIT, async ($, on) => {
  const w = world($, on)
  expect(refusal(await bash($ as never, w, `${CLEAR} && sed -i '' 's/a/b/' src/big.ts`))).toContain('which writes src/big.ts.')
  // sweep-stamps is handed the review's temp folder, which it removes files from: no project key.
  expect(refusal(await bash($ as never, w, 'bash ~/.claude/hooks/lib/issue-spool.sh sweep-stamps src/ review.', {}, 'b2'))).toContain('which writes src/big.ts.')
  expect(refusal(await bash($ as never, w, 'bash payload/hooks/lib/issue-spool.sh clear /w/app', {}, 'b3'))).toContain('which writes src/big.ts.')
})

// Two fast growing files under src, so a folder reach judged file by file holds twice.
const TWO_GROWING = ['\x1efix: stop the crash (#3)', '900\t100\tsrc/big.ts', '\x1eMore', '700\t50\tsrc/pay/stripe.ts'].join('\n')

test('a folder reach whose open issues cannot be read is one hold for the whole command, saying so, and one proceed lets it run (#2636)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.numstat = TWO_GROWING
  w.ctl.lines = 'origin/main:src/big.ts:2400\norigin/main:src/pay/stripe.ts:2000\n'
  w.ctl.gh = () => ({ exitCode: 1, stdout: '', stderr: 'error connecting to api.github.com' })
  const why = refusal(await bash($ as never, w, FIND))
  expect(why).toContain('src reaches every file under it, and its open issues could not be read (error connecting to api.github.com)')
  expect(why).not.toContain('which writes src/big.ts')
  await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON })
  expect((await bash($ as never, w, FIND, {}, 'b2')).result).toBe('done')
  expect(w.judged().length).toBe(0)
})

test('with its open issues unread, a command that names a fast growing file is still held for that file (#2636)', KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.gh = () => ({ exitCode: 1, stdout: '', stderr: 'error connecting to api.github.com' })
  const why = refusal(await bash($ as never, w, `${CLEAR} && sed -i '' 's/a/b/' src/big.ts`))
  expect(why).toContain('which writes src/big.ts.')
  expect(why).toContain('so its growth alone decided')
})

// #2823: `npx vitest run <three test paths> | grep -v ... | tail` was held as a write to a source file
// under one of the folders it named: a tool run through npx handed every word on as a file it may
// write, and a folder it was handed was judged for every held file under it. A test runner changes
// the files it is handed only when a flag says so (vitest -u), so without one its operands are no
// writes. Each runner below ran on this Mac in the 14 days before the fix.
const RUNNERS = [
  'npx vitest run src/ src/lib src/big.test.ts | grep -v "^ok" | tail -20',
  'npx jest src/ src/lib',
  'python3 -m pytest src/ src/lib -q',
  'python3 -m unittest src/big_test.py src/lib',
  'bun test src/ src/lib',
  'node --test src/ src/lib',
]

test('a test runner handed folders holding held files runs, judging no file (#2823)', KIT, async ($, on) => {
  const w = world($, on)
  const ran: string[] = []
  for (const [i, command] of RUNNERS.entries()) {
    const r = await bash($ as never, w, command, {}, `b${i + 1}`)
    ran.push(r.result === 'done' ? `${command}: ran` : `${command}: ${refusal(r)}`)
  }
  expect(ran).toEqual(RUNNERS.map(c => `${c}: ran`))
  expect(w.judged().length).toBe(0)
  expect(w.records().filter(x => x.kind === 'unread')).toEqual([])
})

test('a test runner that really writes a held file is still held: a flag that updates what it is handed, an output option, a redirect, tee, cp, sed -i, a python heredoc (#2823)', KIT, async ($, on) => {
  const w = world($, on)
  const writers = [
    'npx vitest run -u src/',
    'npx vitest run --update src/',
    'npx jest --updateSnapshot src/',
    'python3 -m pytest --snapshot-update src/',
    'bun test --update-snapshots src/',
    'npx vitest run src/ --outputFile=src/big.ts',
    'npx vitest run src/ --outputFile.junit src/big.ts',
    'npx vitest run --outputFile.junit=src/big.ts src/lib',
    'node --test --test-reporter-destination=src/big.ts src/',
    'npx vitest run src/ > src/big.ts',
    'python3 -m pytest src/ 2>&1 | tee src/big.ts',
    'node --test src/ src/lib >> src/big.ts',
    'npx vitest run src/ && cp /tmp/big.ts src/big.ts',
    "npx vitest run src/ && sed -i '' 's/a/b/' src/big.ts",
    "npx vitest run src/ && python3 - <<'EOF'\nopen('src/big.ts', 'w').write('x')\nEOF",
  ]
  const held: string[] = []
  for (const [i, command] of writers.entries()) {
    const r = await bash($ as never, w, command, {}, `b${i + 1}`)
    held.push(r.result === 'done' ? `${command}: ran` : `${command}: ${/which writes (src\/big\.ts|python3 - <<EOF)\./.test(refusal(r)) ? 'held' : refusal(r)}`)
  }
  expect(held).toEqual(writers.map(c => `${c}: held`))
})

// #4332: the test run exemption reads mod-kit's `tests`, which only a test runner's run carries, so a
// module or tool that is no test runner is still judged by every word it is handed.
test('a module or tool that is no test runner, handed a held file, is held (#4332)', KIT, async ($, on) => {
  const w = world($, on)
  const commands = ['python3 -m mytool src/big.ts', 'npx tsx gen.ts src/big.ts']
  const held: string[] = []
  for (const [i, command] of commands.entries()) {
    const r = await bash($ as never, w, command, {}, `b${i + 1}`)
    held.push(r.result === 'done' ? `${command}: ran` : `${command}: ${/which writes src\/big\.ts\./.test(refusal(r)) ? 'held' : refusal(r)}`)
  }
  expect(held).toEqual(commands.map(c => `${c}: held`))
})

// #3856: a script in the session's notes folder, handed a checkout to read and a scratch folder to
// write into, is held for the checkout. Its text is read, and its one write is named by what it is
// handed, which the reader of a python or node program does not follow to the argument that names
// it. So it stays held, and a subagent that may not decide a hold on a command is told what to hand
// back to the main session.
const NOTES = '/notes/s1/3808-count'
const COUNT_PY = "import json, os, sys\nmode, out, tree, work = sys.argv[1:5]\nrows = sorted(os.listdir(os.path.join(tree, 'gen')))\nwith open(os.path.join(out, 'rows.json'), 'w') as f:\n    json.dump(rows, f)\nprint(len(rows))\n"
const MEASURE_TS = "import { readdirSync, writeFileSync } from 'node:fs'\nimport { join } from 'node:path'\nconst [tree, out] = process.argv.slice(2)\nwriteFileSync(join(out, 'measured.json'), JSON.stringify(readdirSync(join(tree, 'gen'))))\n"
const PLANT_PY = "import os, sys\nopen(os.path.join(sys.argv[1], 'gen', 'f1.ts'), 'a').write('x')\n"
const COUNT = `python3 -I -B ${NOTES}/count.py plant /scratch/s1/planted ${APP} /scratch/s1/work`
const MEASURE_RUN = `node ${NOTES}/measure.ts ${APP} /scratch/s1/measured`
const noToolFor = (id: string) =>
  ` If you have no ${DECIDE_TOOL} tool, and one ToolSearch for it finds none, none of that is yours to do: this hold is then final for this command. Do not send it again, and do not reach the same end with another command or tool. Go on with the work that does not need it, and report in your hand back the id of this call (${id}), the command as you sent it and the reason above.`
const handBackFor = (id: string) => ` This hold is not a refusal, and it is yours to decide unless your brief keeps holds on commands for the main session. If it does, neither decide this one nor send the command another way: stop and hand back to the main session the command as you sent it, the id of this call (${id}) and the reason above. The main session can read what the command runs, then run it itself and decide the hold on its own call, or tell you that this one is yours to decide.`
const notesWorld = ($: unknown, on: Parameters<typeof world>[1]) => {
  const w = genWorld($, on, 26)
  w.ctl.folders.push(APP)
  w.files[`${NOTES}/count.py`] = COUNT_PY
  w.files[`${NOTES}/measure.ts`] = MEASURE_TS
  w.files[`${NOTES}/plant.py`] = PLANT_PY
  return w
}
// Why each was held is read from the log, which says it of the checkout the script is handed
// whatever words the hold puts it in.
const heldForCheckout = (w: ReturnType<typeof world>) => w.records().filter(x => x.kind === 'unread').map(x => [x.word, x.decision])

test("a subagent's script handed a checkout to read and a scratch folder to write into is held, and told what to hand back to the main session (#3856)", KIT, async ($, on) => {
  const w = notesWorld($, on)
  for (const [i, command] of [COUNT, MEASURE_RUN].entries()) {
    const why = refusal(await bash($ as never, w, command, { agentId: 'a1' }, `b${i + 1}`))
    expect(why).toContain('The area check held this Bash command')
    expect(why.endsWith(`Then send the Bash command again, unchanged.${handBackFor(`b${i + 1}`)}${noToolFor(`b${i + 1}`)}`)).toBe(true)
  }
  expect(heldForCheckout(w)).toEqual([[APP, 'held'], [APP, 'held']])
  // The hold is still the agent's own to decide where its brief lets it, and the command then runs.
  expect((await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON }, { agentId: 'a1' })).deny).toBeUndefined()
  expect((await bash($ as never, w, COUNT, { agentId: 'a1' }, 'b3')).result).toBe('done')
  // The main session's own run of the same command is held for itself, with nothing to hand back.
  const mine = refusal(await bash($ as never, w, MEASURE_RUN, {}, 'b4'))
  expect(mine).toContain('The area check held this Bash command')
  expect(heldForCheckout(w).at(-1)).toEqual([APP, 'held'])
  expect(mine).not.toContain('hand back')
  expect(mine.endsWith('Then send the Bash command again, unchanged.')).toBe(true)
})

test('a script handed a checkout that only reads and prints, its output sent to a scratch file by the command, runs unheld (#2920, #3856)', KIT, async ($, on) => {
  const w = notesWorld($, on)
  w.files[`${NOTES}/reads.ts`] = "import { readdirSync } from 'node:fs'\nimport { join } from 'node:path'\nconsole.log(JSON.stringify(readdirSync(join(process.argv[2], 'gen'))))\n"
  w.files[`${NOTES}/reads.py`] = "import json, os, sys\nprint(json.dumps(sorted(os.listdir(os.path.join(sys.argv[1], 'gen')))))\n"
  expect((await bash($ as never, w, `node ${NOTES}/reads.ts ${APP} > /scratch/s1/measured.json`, { agentId: 'a1' })).result).toBe('done')
  expect((await bash($ as never, w, `python3 -I -B ${NOTES}/reads.py ${APP} > /scratch/s1/rows.json`, { agentId: 'a1' }, 'b2')).result).toBe('done')
  expect(w.records().filter(x => x.kind === 'unread')).toEqual([])
})

// Each is held today and must stay held: nothing here is read as only reading the checkout.
const HANDED_A_CHECKOUT: [string, string][] = [
  ['a script whose text writes under the checkout it is handed first', `python3 -I -B ${NOTES}/plant.py ${APP} /scratch/s1/work`],
  ['a script whose text cannot be read', `python3 -I -B ${NOTES}/gone.py plant /scratch/s1/planted ${APP} /scratch/s1/work`],
  ['a script named through a variable', `S=${NOTES}/count.py; python3 -I -B "$S" plant /scratch/s1/planted ${APP} /scratch/s1/work`],
  ['a script of the same name in another folder, whose text writes into the checkout', `node /elsewhere/measure.ts ${APP} /scratch/s1/measured`],
]

test("a subagent's script that may write into the checkout it is handed, or cannot be read, stays held, with what to hand back (#3856)", KIT, async ($, on) => {
  const w = notesWorld($, on)
  w.files['/elsewhere/measure.ts'] = "import { writeFileSync } from 'node:fs'\nwriteFileSync(process.argv[2] + '/gen/f1.ts', 'x')\n"
  const held: string[] = []
  for (const [i, [what, command]] of HANDED_A_CHECKOUT.entries()) {
    const r = await bash($ as never, w, command, { agentId: 'a1' }, `s${i + 1}`)
    const why = r.result === 'done' ? 'ran' : refusal(r)
    held.push(why.includes('The area check held this Bash command') && why.endsWith(`${handBackFor(`s${i + 1}`)}${noToolFor(`s${i + 1}`)}`) ? `held: ${what}` : `${what}: ${why}`)
  }
  expect(held).toEqual(HANDED_A_CHECKOUT.map(([what]) => `held: ${what}`))
})

const decidedBy = (w: ReturnType<typeof world>) => w.records().filter(x => x.kind === 'decided').map(x => [x.agent, x.agentType, x.decision, x.reason ?? x.issue, x.call])

test("a reader's proceed on a held command is logged with its reason and its agent type, in the record a builder's decision is logged in, and the command then runs (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { r1: 'reader', k1: 'builder' }
  const why = refusal(await bash($ as never, w, SED, { agentId: 'r1' }))
  expect(why).toContain('The area check held this Bash command')
  expect(why.endsWith(noToolFor('b1'))).toBe(true)
  const d = await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON }, { agentId: 'r1' })
  expect(d.deny).toBe(undefined)
  expect(decidedBy(w)).toEqual([['r1', 'reader', 'proceed', REASON, 'b1']])
  expect((await bash($ as never, w, SED, { agentId: 'r1' }, 'b2')).result).toBe('done')
  await bash($ as never, w, SED, { agentId: 'k1' }, 'b3')
  await decide($ as never, { call: 'b3', decision: 'fold', issue: 41 }, { agentId: 'k1' })
  expect(decidedBy(w)).toEqual([['r1', 'reader', 'proceed', REASON, 'b1'], ['k1', 'builder', 'fold', 41, 'b3']])
  expect(w.records().filter(x => x.kind === 'decided').map(x => [x.v, x.kind, x.path, 'agentTypeUnread' in x])).toEqual([[3, 'decided', 'src/lib/slack.ts', false], [3, 'decided', 'src/lib/slack.ts', false]])
})

test("a reader's fold or restructure is refused, records nothing, asks Dan nothing and leaves the command held, and its proceed is then taken (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { r1: 'reader' }
  await bash($ as never, w, SED, { agentId: 'r1' })
  for (const input of [{ decision: 'fold', issue: 41 }, { decision: 'restructure' }]) {
    const no = refusal(await decide($ as never, { call: 'b1', ...input }, { agentId: 'r1' }))
    expect(no).toContain('A reader changes nothing in a repository')
    expect(no).toContain('its only decision is proceed')
    expect(no).toContain('report in your hand back the id of this call (b1), the command as you sent it and the reason it was held')
  }
  expect(decidedBy(w)).toEqual([])
  expect(Object.keys(w.store).filter(k => k.startsWith('question:'))).toEqual([])
  expect(refusal(await bash($ as never, w, SED, { agentId: 'r1' }, 'b2'))).toContain('The area check held this Bash command')
  expect((await decide($ as never, { call: 'b2', decision: 'proceed', reason: REASON }, { agentId: 'r1' })).deny).toBe(undefined)
  expect(decidedBy(w)).toEqual([['r1', 'reader', 'proceed', REASON, 'b2']])
})

test("a reader's proceed never lets its held edit of a file in a repository through, where a builder's does (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { r1: 'reader', k1: 'builder' }
  expect(refusal(await edit($ as never, w, SLACK, { agentId: 'r1' }))).toContain('The area check held this Edit')
  const no = refusal(await decide($ as never, { call: 'c1', decision: 'proceed', reason: REASON }, { agentId: 'r1' }))
  expect(no).toContain('A reader changes nothing in a repository, and this Edit would change src/lib/slack.ts there, so no decision of yours lets it through')
  expect(no).toContain('report in your hand back the id of this call (c1), the edit as you sent it and the reason it was held')
  expect(decidedBy(w)).toEqual([])
  expect(refusal(await edit($ as never, w, SLACK, { agentId: 'r1' }, 'c2'))).toContain('The area check held this Edit')
  expect(w.passed).toEqual([])
  await edit($ as never, w, SLACK, { agentId: 'k1' }, 'c3')
  expect((await decide($ as never, { call: 'c3', decision: 'proceed', reason: REASON }, { agentId: 'k1' })).deny).toBe(undefined)
  expect((await edit($ as never, w, SLACK, { agentId: 'k1' }, 'c4')).result).toBe('done')
  expect(decidedBy(w)).toEqual([['k1', 'builder', 'proceed', REASON, 'c3']])
})

const onceOf = (w: ReturnType<typeof world>) => w.records().filter(x => x.kind === 'decided').map(x => [x.agent, x.path, x.once])

test("a reader's proceed lets that one command through once and clears nothing: its later Write to the file it named is still held, and so is the same command sent a third time (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { r1: 'reader', k1: 'builder' }
  await bash($ as never, w, SED, { agentId: 'r1' })
  const d = await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON }, { agentId: 'r1' })
  expect(said(d)).toContain('Recorded: the next send of this command is not held for src/lib/slack.ts, and nothing is cleared for a later write there. Another held file the command writes would hold it again. Send the Bash command again yourself, unchanged.')
  expect((await bash($ as never, w, SED, { agentId: 'r1' }, 'b2')).result).toBe('done')
  expect(refusal(await edit($ as never, w, SLACK, { agentId: 'r1' }, 'c1'))).toContain('The area check held this Edit')
  expect(refusal(await bash($ as never, w, SED, { agentId: 'r1' }, 'b3'))).toContain('The area check held this Bash command')
  expect(w.passed).toEqual([`Bash ${SED}`])
  expect(onceOf(w)).toEqual([['r1', 'src/lib/slack.ts', true]])
  await bash($ as never, w, SED, { agentId: 'k1' }, 'b4')
  await decide($ as never, { call: 'b4', decision: 'proceed', reason: REASON }, { agentId: 'k1' })
  expect((await edit($ as never, w, SLACK, { agentId: 'k1' }, 'c2')).result).toBe('done')
  expect(onceOf(w)).toEqual([['r1', 'src/lib/slack.ts', true], ['k1', 'src/lib/slack.ts', undefined]])
})

test("a reader's proceed on a command whose file cannot be named lets it through once, where a builder's clears that command for good (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { r1: 'reader', k1: 'builder' }
  expect(refusal(await bash($ as never, w, BUILT, { agentId: 'r1' }))).toContain('The area check held this Bash command')
  expect((await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON }, { agentId: 'r1' })).deny).toBe(undefined)
  expect((await bash($ as never, w, BUILT, { agentId: 'r1' }, 'b2')).result).toBe('done')
  expect(refusal(await bash($ as never, w, BUILT, { agentId: 'r1' }, 'b3'))).toContain('The area check held this Bash command')
  await bash($ as never, w, BUILT, { agentId: 'k1' }, 'b4')
  await decide($ as never, { call: 'b4', decision: 'proceed', reason: REASON }, { agentId: 'k1' })
  expect((await bash($ as never, w, BUILT, { agentId: 'k1' }, 'b5')).result).toBe('done')
  expect((await bash($ as never, w, BUILT, { agentId: 'k1' }, 'b6')).result).toBe('done')
  expect(onceOf(w)).toEqual([['r1', '$OUT/big.ts', true], ['k1', '$OUT/big.ts', undefined]])
})

test("a reader's proceed asks for no line in the branch's pull request, where a builder's on the same file does (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { r1: 'reader', k1: 'builder' }
  const pr = 'gh pr create --title "Feature" --body "Adds the feature"'
  await bash($ as never, w, SED, { agentId: 'r1' })
  await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON }, { agentId: 'r1' })
  expect(refusal(await bash($ as never, w, pr, {}, 'p1'))).toBe('')
  await bash($ as never, w, SED, { agentId: 'k1' }, 'b2')
  await decide($ as never, { call: 'b2', decision: 'proceed', reason: REASON }, { agentId: 'k1' })
  expect(refusal(await bash($ as never, w, pr, {}, 'p2'))).toContain(`Area check: src/lib/slack.ts: proceed, ${REASON}`)
})

test("a proceed by an agent whose type cannot be read asks for its line in the branch's pull request, since it may be a builder's (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  const pr = 'gh pr create --title "Feature" --body "Adds the feature"'
  await bash($ as never, w, SED, { agentId: 'u1' })
  expect((await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON }, { agentId: 'u1' })).deny).toBe(undefined)
  expect(onceOf(w)).toEqual([['u1', 'src/lib/slack.ts', true]])
  expect(refusal(await bash($ as never, w, pr, {}, 'p1'))).toContain(`Area check: src/lib/slack.ts: proceed, ${REASON}`)
})

const UNREAD_TYPE = (why: string) => `The area check could not read which type of agent you are (${why}), so it holds you to the rule for a reader. A reader changes nothing in a repository`

test('an agent whose type cannot be read is held to the rule for a reader, told why, and its one proceed on a command is recorded with the type marked unread (#5706)', KIT, async ($, on) => {
  const w = world($, on)
  await bash($ as never, w, SED, { agentId: 'u1' })
  const fold = refusal(await decide($ as never, { call: 'b1', decision: 'fold', issue: 41 }, { agentId: 'u1' }))
  expect(fold).toContain(`${UNREAD_TYPE('Claude Code lists no type for this agent')}, so it has nothing to fold a fix into and no file to restructure: its only decision is proceed`)
  expect(refusal(await decide($ as never, { call: 'b1', decision: 'restructure' }, { agentId: 'u1' }))).toContain(UNREAD_TYPE('Claude Code lists no type for this agent'))
  expect(w.records().filter(x => x.kind === 'decided')).toEqual([])
  expect(Object.keys(w.store).filter(k => k.startsWith('question:'))).toEqual([])
  const taken = await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON }, { agentId: 'u1' })
  expect(taken.deny).toBe(undefined)
  expect(said(taken)).toContain('The area check could not read which type of agent you are (Claude Code lists no type for this agent), so it holds you to the rule for a reader. Recorded: the next send of this command is not held for src/lib/slack.ts, and nothing is cleared for a later write there.')
  expect((await bash($ as never, w, SED, { agentId: 'u1' }, 'b2')).result).toBe('done')
  w.ctl.agentsFail = 'the agent list could not be read'
  await edit($ as never, w, SLACK, { agentId: 'u2' }, 'c1')
  for (const input of [{ decision: 'proceed', reason: REASON }, { decision: 'fold', issue: 41 }, { decision: 'restructure' }]) {
    const no = refusal(await decide($ as never, { call: 'c1', ...input }, { agentId: 'u2' }))
    expect(no).toContain(`${UNREAD_TYPE('the agent list could not be read')}, and this Edit would change src/lib/slack.ts there, so no decision of yours lets it through`)
  }
  expect(refusal(await edit($ as never, w, SLACK, { agentId: 'u2' }, 'c2'))).toContain('The area check held this Edit')
  w.ctl.agentsFail = undefined
  await edit($ as never, w, SLACK, {}, 'c3')
  expect((await decide($ as never, { call: 'c3', decision: 'proceed', reason: REASON })).deny).toBe(undefined)
  expect(w.records().filter(x => x.kind === 'decided').map(x => [x.agent, x.agentType, x.agentTypeUnread, x.once, 'agentType' in x])).toEqual([
    ['u1', null, 'Claude Code lists no type for this agent', true, true],
    [null, undefined, undefined, undefined, false],
  ])
})

test("a reader's proceed never lets an edit the check could not judge through, and the edit stays held, where a builder's is let through once (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { r1: 'reader', k1: 'builder' }
  w.ctl.branchThrows = true
  await edit($ as never, w, SLACK, { agentId: 'r1' })
  await edit($ as never, w, SLACK, { agentId: 'r1' }, 'c2')
  const no = refusal(await decide($ as never, { call: 'c2', decision: 'proceed', reason: REASON }, { agentId: 'r1' }))
  expect(no).toBe('A reader changes nothing in a repository, and this Edit to src/lib/slack.ts could not be judged, so no decision of yours lets it through: wait a minute and send it again, unchanged, and the check judges it then. While it stays held, go on with the work that does not need it, and report in your hand back the id of this call (c2), the call as you sent it and the reason it was held.')
  expect(refusal(await edit($ as never, w, SLACK, { agentId: 'r1' }, 'c3'))).toContain('3 times in a row')
  expect(w.passed).toEqual([])
  expect(unjudgedIn(w)).toEqual([])
  await edit($ as never, w, SLACK, { agentId: 'k1' }, 'c4')
  await edit($ as never, w, SLACK, { agentId: 'k1' }, 'c5')
  expect((await decide($ as never, { call: 'c5', decision: 'proceed', reason: REASON }, { agentId: 'k1' })).deny).toBe(undefined)
  expect((await edit($ as never, w, SLACK, { agentId: 'k1' }, 'c6')).result).toBe('done')
  expect(unjudgedIn(w)).toEqual([expect.objectContaining({ agent: 'k1', agentType: 'builder', path: SLACK, decision: 'proceed', reason: REASON })])
})

test("a reader's proceed on a command the check could not judge is taken, and logged with its agent type when the pass is spent (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { r1: 'reader' }
  w.ctl.writesThrows = true
  await bash($ as never, w, SED, { agentId: 'r1' })
  expect(refusal(await bash($ as never, w, SED, { agentId: 'r1' }, 'b2'))).toContain('a second time')
  expect((await decide($ as never, { call: 'b2', decision: 'proceed', reason: REASON }, { agentId: 'r1' })).deny).toBe(undefined)
  w.ctl.agentsFail = 'the agent list could not be read'
  expect((await bash($ as never, w, SED, { agentId: 'r1' }, 'b3')).result).toBe('done')
  expect(unjudgedIn(w)).toEqual([expect.objectContaining({ agent: 'r1', agentType: 'reader', decision: 'proceed', reason: REASON })])
})

const OTHER = "awk 1 src/lib/slack.ts > src/lib/slack.ts"

test("a reader's proceed on a command the check could not judge is spent by that command alone: its Edit of the file the command named stays held, and so does another command naming that file (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { r1: 'reader', r2: 'reader', r3: 'reader' }
  w.ctl.branchThrows = true
  await bash($ as never, w, SED, { agentId: 'r1' })
  expect(refusal(await bash($ as never, w, SED, { agentId: 'r1' }, 'b2'))).toContain('a second time')
  expect((await decide($ as never, { call: 'b2', decision: 'proceed', reason: REASON }, { agentId: 'r1' })).deny).toBe(undefined)
  expect(refusal(await edit($ as never, w, SLACK, { agentId: 'r1' }, 'c1'))).toContain('The area check could not judge this Edit to src/lib/slack.ts 3 times in a row')
  await bash($ as never, w, SED, { agentId: 'r2' }, 'b3')
  await bash($ as never, w, SED, { agentId: 'r2' }, 'b4')
  expect((await decide($ as never, { call: 'b4', decision: 'proceed', reason: REASON }, { agentId: 'r2' })).deny).toBe(undefined)
  expect(refusal(await bash($ as never, w, OTHER, { agentId: 'r2' }, 'b5'))).toContain('The area check could not judge this Bash command 3 times in a row')
  expect(w.passed).toEqual([])
  expect(unjudgedIn(w)).toEqual([])
  await bash($ as never, w, SED, { agentId: 'r3' }, 'b6')
  await bash($ as never, w, SED, { agentId: 'r3' }, 'b7')
  expect((await decide($ as never, { call: 'b7', decision: 'proceed', reason: REASON }, { agentId: 'r3' })).deny).toBe(undefined)
  expect((await bash($ as never, w, SED, { agentId: 'r3' }, 'b8')).result).toBe('done')
  expect(w.passed).toEqual([`Bash ${SED}`])
  expect(unjudgedIn(w)).toEqual([expect.objectContaining({ agent: 'r3', agentType: 'reader', decision: 'proceed', reason: REASON })])
})

test("an edit that could not be judged once, then a command naming its file, lets a reader or an agent of unread type decide the command and never passes the edit (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { r1: 'reader' }
  w.ctl.branchThrows = true
  for (const agentId of ['r1', 'u1']) {
    await edit($ as never, w, SLACK, { agentId }, `${agentId}c1`)
    expect(refusal(await bash($ as never, w, SED, { agentId }, `${agentId}b2`))).toContain('a second time')
    expect((await decide($ as never, { call: `${agentId}b2`, decision: 'proceed', reason: REASON }, { agentId })).deny).toBe(undefined)
    expect(refusal(await edit($ as never, w, SLACK, { agentId }, `${agentId}c3`))).toContain('The area check could not judge this Edit to src/lib/slack.ts 3 times in a row')
  }
  expect(w.passed).toEqual([])
  expect(unjudgedIn(w)).toEqual([])
})

test("Dan is not offered Fold in on the hold of a reader, or of an agent whose type cannot be read, since neither can fold, and is on a builder's (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { r1: 'reader', k1: 'builder' }
  w.ctl.answer = 'afk'
  await bash($ as never, w, SED, { agentId: 'r1' })
  await askDan($ as never, 'b1')
  await bash($ as never, w, SED, { agentId: 'u1' }, 'b2')
  await askDan($ as never, 'b2')
  await bash($ as never, w, SED, { agentId: 'k1' }, 'b3')
  await askDan($ as never, 'b3')
  expect(w.asked.map(q => q.options.map(o => o.label))).toEqual([
    ['Restructure first', 'Proceed anyway'],
    ['Restructure first', 'Proceed anyway'],
    ['Restructure first', 'Proceed anyway', 'Fold in'],
  ])
})

const TWO = "sed -i '' 's/a/b/' src/lib/slack.ts src/big.ts"
const PR = 'gh pr create --title "Feature" --body "Adds the feature"'

test("a proceed by a reader, or by an agent whose type cannot be read, covers only the held file its hold listed: a second held file the command writes holds the command again, each file gets its own record, and the unread type owes a pull request line for each (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { r1: 'reader' }
  for (const [n, agentId] of ['r1', 'u1'].entries()) {
    expect(refusal(await bash($ as never, w, TWO, { agentId }, `${agentId}1`))).toContain('The area check held this Bash command, which writes src/lib/slack.ts')
    expect((await decide($ as never, { call: `${agentId}1`, decision: 'proceed', reason: REASON }, { agentId })).deny).toBe(undefined)
    expect(refusal(await bash($ as never, w, TWO, { agentId }, `${agentId}2`))).toContain('The area check held this Bash command, which writes src/big.ts')
    expect(w.passed.length).toBe(n)
    expect((await decide($ as never, { call: `${agentId}2`, decision: 'proceed', reason: REASON }, { agentId })).deny).toBe(undefined)
    expect((await bash($ as never, w, TWO, { agentId }, `${agentId}3`)).result).toBe('done')
    expect(refusal(await bash($ as never, w, TWO, { agentId }, `${agentId}4`))).toContain('The area check held this Bash command, which writes src/lib/slack.ts')
    expect(refusal(await edit($ as never, w, SLACK, { agentId }, `${agentId}5`))).toContain('The area check held this Edit')
  }
  expect(w.passed).toEqual([`Bash ${TWO}`, `Bash ${TWO}`])
  expect(onceOf(w)).toEqual([
    ['r1', 'src/lib/slack.ts', true],
    ['r1', 'src/big.ts', true],
    ['u1', 'src/lib/slack.ts', true],
    ['u1', 'src/big.ts', true],
  ])
  const owed = refusal(await bash($ as never, w, PR, {}, 'p1'))
  expect(owed).toContain('the description lacks the area check line for 2 files')
  expect(owed).toContain(`Area check: src/lib/slack.ts: proceed, ${REASON}`)
  expect(owed).toContain(`Area check: src/big.ts: proceed, ${REASON}`)
})

test("a builder's command over two held files is held for each in turn, and owes a record and a pull request line for each (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { k1: 'builder' }
  expect(refusal(await bash($ as never, w, TWO, { agentId: 'k1' }))).toContain('The area check held this Bash command, which writes src/lib/slack.ts')
  expect((await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON }, { agentId: 'k1' })).deny).toBe(undefined)
  expect(refusal(await bash($ as never, w, TWO, { agentId: 'k1' }, 'b2'))).toContain('The area check held this Bash command, which writes src/big.ts')
  expect(w.passed).toEqual([])
  expect((await decide($ as never, { call: 'b2', decision: 'proceed', reason: REASON }, { agentId: 'k1' })).deny).toBe(undefined)
  expect((await bash($ as never, w, TWO, { agentId: 'k1' }, 'b3')).result).toBe('done')
  expect(onceOf(w)).toEqual([['k1', 'src/lib/slack.ts', undefined], ['k1', 'src/big.ts', undefined]])
  const owed = refusal(await bash($ as never, w, PR, {}, 'p1'))
  expect(owed).toContain('the description lacks the area check line for 2 files')
  expect(owed).toContain(`Area check: src/big.ts: proceed, ${REASON}`)
})

test("a pass whose spending write does not land lets nothing run: the command is judged again with no pass and held, and the pass still buys one run once the store writes (#5706)", KIT, async ($, on) => {
  const w = world($, on)
  w.ctl.agents = { r1: 'reader' }
  let refusing = false
  on('state.set', async (_$, e, next) => (refusing && (e as { plugin?: string; key?: string }).plugin === 'area-check' && (e as { key?: string }).key === 'judged' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  await bash($ as never, w, SED, { agentId: 'r1' })
  expect((await decide($ as never, { call: 'b1', decision: 'proceed', reason: REASON }, { agentId: 'r1' })).deny).toBe(undefined)
  refusing = true
  expect(refusal(await bash($ as never, w, SED, { agentId: 'r1' }, 'b2'))).toContain('The area check held this Bash command, which writes src/lib/slack.ts')
  expect(w.passed).toEqual([])
  refusing = false
  expect((await bash($ as never, w, SED, { agentId: 'r1' }, 'b3')).result).toBe('done')
  expect(w.passed).toEqual([`Bash ${SED}`])
  expect(onceOf(w)).toEqual([['r1', 'src/lib/slack.ts', true]])
})
