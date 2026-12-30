#!/bin/bash
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}

if ! command -v node >/dev/null 2>&1; then
  echo "FAIL: node is not installed, so the bigger is better guard's record calls could not be run"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-records.XXXXXX")"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
EXPECTED=29

cat >"$TMP/run.mjs" <<'JS'
import { spawnSync } from 'node:child_process'
import { mkdirSync, writeFileSync, readFileSync, existsSync, readdirSync, chmodSync, rmSync, symlinkSync, lstatSync, realpathSync } from 'node:fs'
const [recordsPath, base, casesPath] = process.argv.slice(2)
const R = await import(recordsPath)
// The cases the test world's stand ins for the two page programs are held to.
const F = await import(casesPath)
const { DECISIONS, EVENTS, ERRORS, ROTATE_BYTES, ROTATE_SCRIPT, appendArgv, lineOf, linesIn, readArgv, recordFolder, rotateArgv } = R
const say = (name, ok, evidence) => console.log(ok ? `PASS\t${name}` : `FAIL\t${name}\t${evidence}`)
const unmeasured = (name, why) => console.log(`UNMEASURED\t${name}\t${why}`)
let n = 0
let k = 0
const home = () => {
  const h = `${base}/h${k++}`
  mkdirSync(h, { recursive: true })
  return h
}
const run = (argv, input) => spawnSync(argv[0], argv.slice(1), { encoding: 'utf8', ...(input === undefined ? {} : { input }) })
// One line appended as the mod appends it: the folder from recordFolder, the call from appendArgv.
const append = (h, set, file, rest) => {
  const f = recordFolder(h, set)
  if ('why' in f) return { why: f.why }
  return { dir: f.dir, r: run(appendArgv(f.dir, file), JSON.stringify(lineOf('offered', Date.UTC(2026, 11, 2, 15, 0, 0), 's1', false, rest)) + '\n') }
}
// The rotation with a bound a test can reach without writing megabytes; the last check runs the mod's own.
const rotate = (dir, stamp, max) => run(['/bin/sh', '-c', ROTATE_SCRIPT, 'bigger-is-better', dir, stamp, String(max), EVENTS])
// A file that is not there reads as a marker, and a line that is no JSON stays in the list as one,
// so the check reading it fails by its own name with evidence, where a throw would end the run and
// lose every verdict.
const text = (file) => (existsSync(file) ? readFileSync(file, 'utf8') : '(no such file)')
const lines = (file) => text(file).split('\n').filter(Boolean).map(l => {
  try {
    return JSON.parse(l)
  } catch {
    return { notJson: l.slice(0, 40) }
  }
})
const tree = (d) => (existsSync(d) ? readdirSync(d, { recursive: true }).map(String).sort().join(',') : '(none)')
const isRoot = typeof process.getuid === 'function' && process.getuid() === 0

// ---- Where the writes land ----
{
  n++
  const h = home()
  const proof = `${base}/proof${k}`
  const files = [DECISIONS, EVENTS, ERRORS].map(file => append(h, proof, file, { offer: 'o1' }))
  const landed = tree(proof)
  const underHome = tree(h)
  say('with the variable set, every line lands in the folder it names and nothing is made under HOME', files.every(f => f.r?.status === 0) && landed === 'decisions.jsonl,errors.jsonl,events.jsonl' && underHome === '', `landed=${landed} underHome=${underHome} status=${files.map(f => f.r?.status)}`)
}
{
  n++
  const h = home()
  const a = append(h, undefined, DECISIONS, { offer: 'o1' })
  const b = append(h, '', EVENTS, { offer: 'o1' })
  const landed = tree(h)
  say('with the variable unset or empty, the lines land in the folder beside ~/.claude', a.r?.status === 0 && b.r?.status === 0 && landed === '.claude-bigger-is-better,.claude-bigger-is-better/decisions.jsonl,.claude-bigger-is-better/events.jsonl', `landed=${landed}`)
}
{
  n++
  const h = home()
  const a = append(h, 'proof-run', DECISIONS, { offer: 'o1' })
  const b = append(h, '~/proof-run', DECISIONS, { offer: 'o1' })
  const here = existsSync('proof-run') || existsSync('~')
  say('a value that is no absolute path gives no folder, so nothing is written anywhere', a.why !== undefined && b.why !== undefined && tree(h) === '' && !here, `a=${JSON.stringify(a)} b=${JSON.stringify(b)} home=${tree(h)} cwd=${here}`)
}
{
  n++
  const h = home()
  append(h, undefined, DECISIONS, { offer: 'o1' })
  append(h, undefined, DECISIONS, { offer: 'o2' })
  const got = lines(`${h}/.claude-bigger-is-better/${DECISIONS}`)
  say('a second append adds a line and keeps the first, each carrying its version and whether the session was headless', got.length === 2 && got[0].offer === 'o1' && got[1].offer === 'o2' && got.every(l => l.v === 1 && l.headless === false && l.kind === 'offered'), JSON.stringify(got))
}
{
  n++
  if (isRoot) unmeasured('a decisions file that cannot be written does not stop the errors file', 'running as root, which no file mode refuses')
  else {
    const h = home()
    const d = `${h}/.claude-bigger-is-better`
    append(h, undefined, DECISIONS, { offer: 'o1' })
    chmodSync(`${d}/${DECISIONS}`, 0o444)
    const refused = append(h, undefined, DECISIONS, { offer: 'o2' })
    const kept = append(h, undefined, ERRORS, { doing: 'write the decisions line', error: 'Permission denied' })
    say('a decisions file that cannot be written fails its own append, and the errors file is still written by its own call', refused.r.status !== 0 && kept.r.status === 0 && lines(`${d}/${DECISIONS}`).length === 1 && lines(`${d}/${ERRORS}`).length === 1, `decisions=${refused.r.status} errors=${kept.r.status}`)
  }
}

// ---- The read ----
{
  n++
  const h = home()
  const d = `${h}/.claude-bigger-is-better`
  append(h, undefined, DECISIONS, { offer: 'o1' })
  append(h, undefined, DECISIONS, { offer: 'o2' })
  writeFileSync(`${d}/${DECISIONS}`, text(`${d}/${DECISIONS}`) + '{"v":1,"kind":"off\n')
  const before = text(`${d}/${DECISIONS}`)
  const r = run(readArgv(d, DECISIONS))
  const got = linesIn(r.stdout)
  say("the mod's own read hands back every line as it was written, oldest first, counts a half written one, and changes nothing", r.status === 0 && r.stdout === before && got.lines.length === 2 && got.lines[0].offer === 'o1' && got.lines[1].offer === 'o2' && got.unread === 1 && tree(d) === 'decisions.jsonl', `status=${r.status} got=${JSON.stringify(got)} tree=${tree(d)}`)
}
{
  n++
  const h = home()
  const d = `${h}/.claude-bigger-is-better`
  const none = run(readArgv(d, EVENTS))
  const made = tree(h)
  if (isRoot) unmeasured('a file that cannot be read fails its read', 'running as root, which no file mode refuses')
  else {
    append(h, undefined, EVENTS, { offer: 'o1' })
    chmodSync(`${d}/${EVENTS}`, 0o000)
    const refused = run(readArgv(d, EVENTS))
    chmodSync(`${d}/${EVENTS}`, 0o644)
    say('a file not there yet reads as nothing and makes no folder, and one that cannot be read fails saying why', none.status === 0 && none.stdout === '' && made === '' && refused.status !== 0 && refused.stdout === '' && refused.stderr.trim() !== '', `none=${none.status} "${none.stdout}" made=${made} refused=${refused.status} "${refused.stderr.trim()}"`)
  }
}

// ---- The rotation ----
const filled =(bytes) => 'x'.repeat(bytes - 1) + '\n'
const seeded = () => {
  const d = `${home()}/.claude-bigger-is-better`
  mkdirSync(d, { recursive: true })
  return d
}
{
  n++
  const d = seeded()
  writeFileSync(`${d}/${EVENTS}`, filled(100))
  const r = rotate(d, 'stamp', 100)
  say('an events file at the bound is left where it is, and no folder is made for it', r.status === 0 && tree(d) === 'events.jsonl' && text(`${d}/${EVENTS}`) === filled(100), `status=${r.status} tree=${tree(d)} err=${r.stderr}`)
}
{
  n++
  const d = seeded()
  const r = rotate(d, 'stamp', 100)
  say('with no events file there is nothing to rotate, and nothing is made', r.status === 0 && tree(d) === '', `status=${r.status} tree=${tree(d)} err=${r.stderr}`)
}
{
  n++
  const d = seeded()
  const body = filled(101)
  writeFileSync(`${d}/${EVENTS}`, body)
  const r = rotate(d, '2026-12-02T15-00-00-000Z-s1', 100)
  const moved = `${d}/rotated/2026-12-02T15-00-00-000Z-s1.events.jsonl`
  say('an events file one byte over the bound is moved aside whole, under the stamp', r.status === 0 && !existsSync(`${d}/${EVENTS}`) && existsSync(moved) && readFileSync(moved, 'utf8') === body, `status=${r.status} tree=${tree(d)} err=${r.stderr}`)
}
{
  n++
  const d = seeded()
  writeFileSync(`${d}/${EVENTS}`, filled(500))
  rotate(d, 'stamp', 100)
  const h = d.slice(0, -'/.claude-bigger-is-better'.length)
  append(h, undefined, EVENTS, { offer: 'after' })
  const got = lines(`${d}/${EVENTS}`)
  say('the first line written after a rotation begins a new events file', got.length === 1 && got[0].offer === 'after' && tree(d) === 'events.jsonl,rotated,rotated/stamp.events.jsonl', `tree=${tree(d)} got=${JSON.stringify(got)}`)
}
{
  n++
  const d = seeded()
  const big = filled(5000)
  for (const f of [DECISIONS, ERRORS, EVENTS]) writeFileSync(`${d}/${f}`, big)
  const r = rotate(d, 'stamp', 100)
  say('a rotation of the events file moves neither the decisions file nor the errors file, however big', r.status === 0 && text(`${d}/${DECISIONS}`) === big && text(`${d}/${ERRORS}`) === big && tree(d) === 'decisions.jsonl,errors.jsonl,rotated,rotated/stamp.events.jsonl', `status=${r.status} tree=${tree(d)}`)
}
{
  n++
  const d = seeded()
  const body = filled(ROTATE_BYTES + 1)
  for (const f of [DECISIONS, ERRORS, EVENTS]) writeFileSync(`${d}/${f}`, body)
  const both = [EVENTS, ERRORS].map(f => run(rotateArgv(d, 'stamp', f)))
  append(d.slice(0, -'/.claude-bigger-is-better'.length), undefined, ERRORS, { offer: 'after' })
  const kept = lines(`${d}/${ERRORS}`)
  const whole = [EVENTS, ERRORS].every(f => text(`${d}/rotated/stamp.${f}`) === body)
  say('#5606: the errors file is moved aside whole beside the events file of the same start, the next error begins a new one, and the decisions file stays', both.every(r => r.status === 0) && whole && kept.length === 1 && kept[0].offer === 'after' && text(`${d}/${DECISIONS}`) === body && tree(d) === 'decisions.jsonl,errors.jsonl,rotated,rotated/stamp.errors.jsonl,rotated/stamp.events.jsonl', `status=${both.map(r => r.status)} err=${both.map(r => r.stderr)} whole=${whole} kept=${kept.length} tree=${tree(d)}`)
}
{
  n++
  const d = seeded()
  const body = filled(500)
  writeFileSync(`${d}/${EVENTS}`, body)
  mkdirSync(`${d}/rotated`)
  writeFileSync(`${d}/rotated/stamp.events.jsonl`, 'an earlier rotation\n')
  const r = rotate(d, 'stamp', 100)
  say('a name already taken is never written over: the rotation fails saying so and both files stay as they were', r.status === 1 && /already exists/.test(r.stderr) && text(`${d}/${EVENTS}`) === body && text(`${d}/rotated/stamp.events.jsonl`) === 'an earlier rotation\n', `status=${r.status} err=${r.stderr}`)
}
{
  n++
  if (isRoot) unmeasured('a rename that fails leaves the events file where it was', 'running as root, which no folder mode refuses')
  else {
    const d = seeded()
    const body = filled(500)
    writeFileSync(`${d}/${EVENTS}`, body)
    mkdirSync(`${d}/rotated`)
    chmodSync(`${d}/rotated`, 0o555)
    const r = rotate(d, 'stamp', 100)
    chmodSync(`${d}/rotated`, 0o755)
    say('a rename that fails while the file is still too big fails saying why, and the file is where it was, byte for byte', r.status === 1 && r.stderr.trim() !== '' && text(`${d}/${EVENTS}`) === body && tree(d) === 'events.jsonl,rotated', `status=${r.status} err=${r.stderr} tree=${tree(d)}`)
  }
}
{
  n++
  const at = [EVENTS, ERRORS].map(f => {
    const d = seeded()
    writeFileSync(`${d}/${f}`, filled(ROTATE_BYTES))
    const under = run(rotateArgv(d, 'first', f))
    const stayed = tree(d) === f
    writeFileSync(`${d}/${f}`, filled(ROTATE_BYTES + 1))
    const over = run(rotateArgv(d, 'second', f))
    return { ok: under.status === 0 && stayed && over.status === 0 && tree(d) === `rotated,rotated/second.${f}`, seen: `${f} under=${under.status} stayed=${stayed} over=${over.status} tree=${tree(d)}` }
  })
  say("the mod's own call rotates the events file and the errors file at 4 MiB: a file of exactly that is left, and one byte more is moved", ROTATE_BYTES === 4 * 1024 * 1024 && at.every(a => a.ok), `bound=${ROTATE_BYTES} ${at.map(a => a.seen).join(' ')}`)
}
{
  n++
  const d = `${home()}/records`
  const argv = R.pageArgv(d, 'o1')
  const where = argv[argv.length - 1]
  const first = run(argv, '<main>first</main>\n')
  const one = text(where)
  const second = run(argv, '<main>second, and shorter</main>')
  say('a page that explains an offer is written whole into a folder the call makes, and a second write replaces the first with nothing left beside it', first.status === 0 && one === '<main>first</main>\n' && second.status === 0 && text(where) === '<main>second, and shorter</main>' && where === `${d}/pages/o1.html` && tree(d) === 'pages,pages/o1.html', `first=${first.status} second=${second.status} where=${where} tree=${tree(d)} text=${text(where).slice(0, 60)}`)
}
{
  n++
  if (isRoot) unmeasured('a page that cannot be written fails, and the page before it stays', 'running as root, which no folder mode refuses')
  else {
    const d = `${home()}/records`
    const argv = R.pageArgv(d, 'o1')
    const where = argv[argv.length - 1]
    run(argv, 'the page before')
    chmodSync(`${d}/pages`, 0o555)
    const r = run(argv, 'the page after')
    chmodSync(`${d}/pages`, 0o755)
    say('a page that cannot be written fails saying why, and the page before it stays as it was', r.status !== 0 && r.stderr.trim() !== '' && text(where) === 'the page before', `status=${r.status} stderr=${r.stderr.slice(0, 80)} text=${text(where).slice(0, 40)}`)
  }
}
{
  n++
  const d = `${home()}/records`
  const read = R.pageReadArgv(d, 'o1', 1000)
  const none = run(read)
  const made = tree(d)
  run(R.pageArgv(d, 'o1'), '<main>the page</main>\n')
  const whole = run(read)
  writeFileSync(`${d}/pages/o1.html`, '')
  const empty = run(read)
  const told = R.PAGE_ABSENT > 1 && none.status === R.PAGE_ABSENT && none.stdout === '' && made === '(none)' && whole.status === 0 && whole.stdout === '<main>the page</main>\n' && empty.status === 0 && empty.stdout === ''
  const evidence = `absent=${R.PAGE_ABSENT} none=${none.status} "${none.stdout}" made=${made} whole=${whole.status} "${whole.stdout.trim()}" empty=${empty.status} "${empty.stdout}"`
  if (isRoot) unmeasured('a page that cannot be read fails its read', 'running as root, which no file mode refuses')
  else {
    chmodSync(`${d}/pages/o1.html`, 0o000)
    const refused = run(read)
    chmodSync(`${d}/pages/o1.html`, 0o644)
    say("the read of a page prints it whole, tells a page that is not there by its own exit and makes no folder, reads an empty page as there, and fails another way on one it cannot read", told && refused.status !== 0 && refused.status !== R.PAGE_ABSENT && refused.status !== R.PAGE_OVER && refused.stderr.trim() !== '', `${evidence} refused=${refused.status} "${refused.stderr.trim()}"`)
  }
}
{
  // The most a page read is handed, held on real files: the page as the guard writes it, with a
  // letter of two bytes in it, is under its own most, and no file over that most is printed, however
  // large. The file with no end is read under a clock, so a read that never stopped fails here by
  // name and does not hang the suite.
  n++
  const d = `${home()}/records`
  const file = `${d}/pages/o1.html`
  const page = '<main>café</main>\n'
  const most = R.pageMost(page)
  const read = R.pageReadArgv(d, 'o1', most)
  const size = (r) => `${r.status} ${Buffer.byteLength(r.stdout ?? '')}b`
  run(R.pageArgv(d, 'o1'), page)
  const own = run(read)
  writeFileSync(file, 'x'.repeat(most))
  const at = run(read)
  writeFileSync(file, 'x'.repeat(most + 1))
  const over = run(read)
  writeFileSync(file, 'x'.repeat(5_000_000))
  const far = run(read)
  rmSync(file)
  symlinkSync('/dev/zero', file)
  const endless = spawnSync(read[0], read.slice(1), { encoding: 'utf8', timeout: 10_000 })
  const again = run(R.pageArgv(d, 'o1'), page)
  const put = again.status === 0 && !lstatSync(file).isSymbolicLink() && text(file) === page
  const isOver = (r) => r.status === R.PAGE_OVER && r.stdout === ''
  say('the read of a page reads no more of a file than the most it is handed: the page as written and a file of exactly that many bytes are printed whole, a file one byte over, one of five million bytes and one with no end each print nothing and exit as over, and the page is then written over the file with no end',
    R.PAGE_OVER > 1 && R.PAGE_OVER !== R.PAGE_ABSENT && Buffer.byteLength(page) <= most && own.status === 0 && own.stdout === page && at.status === 0 && at.stdout === 'x'.repeat(most) && isOver(over) && isOver(far) && isOver(endless) && put,
    `over=${R.PAGE_OVER} most=${most} page=${Buffer.byteLength(page)}b own=${size(own)} at=${size(at)} over=${size(over)} far=${size(far)} endless=${size(endless)} signal=${endless.signal} put=${put}`)
}
{
  // The search of a file for the guard's mark, on this machine's own grep, which bounds how often a
  // pattern may repeat: the line a page is marked on comes back whole from a file of any size and
  // any bytes, a file with no mark prints nothing and is no failure, a file that cannot be read is
  // a failure and never a file with no mark, and a path with no file at it exits as absent. A copy
  // of a page is read through the same bounded read as the page itself.
  n++
  const h = home()
  const MARK = 'bigger-is-better-offer'
  const line = `<meta name="${MARK}" content="${'o'.repeat(80)}">`
  const put = (name, bytes) => {
    writeFileSync(`${h}/${name}`, bytes)
    return `${h}/${name}`
  }
  const got = (r) => `${r.status}:${JSON.stringify((r.stdout ?? '').slice(0, 160))}:${(r.stderr ?? '').trim().slice(0, 80)}`
  const marked = run(R.marksArgv(put('marked.html', Buffer.concat([Buffer.from(`<!DOCTYPE html>\n<head>\n${line}\n</head>\n<p>`), Buffer.from([0xff, 0xfe, 0x00]), Buffer.from('</p>\n')])), MARK))
  const plain = run(R.marksArgv(put('plain.html', '<p>no mark here</p>\n'), MARK))
  const big = run(R.marksArgv(put('big.html', `${'x'.repeat(3_000_000)}\n${line}\n${'y'.repeat(3_000_000)}`), MARK))
  const shut = put('shut.html', `${line}\n`)
  chmodSync(shut, 0o000)
  // Root reads a file whatever its mode, so there the unreadable file cannot be made and is not judged.
  const unread = process.getuid?.() === 0 ? { status: 2, stdout: '', stderr: 'not judged as root' } : run(R.marksArgv(shut, MARK))
  const absent = run(R.marksArgv(`${h}/absent.html`, MARK))
  const folder = run(R.marksArgv(h, MARK))
  const page = `${line}\n<main>café</main>\n`
  const copy = put('copy.html', page)
  const whole = run(R.copyReadArgv(copy, R.pageMost(page)))
  const over = run(R.copyReadArgv(put('long.html', 'x'.repeat(R.pageMost(page) + 1)), R.pageMost(page)))
  const gone = run(R.copyReadArgv(`${h}/absent.html`, R.pageMost(page)))
  say("the search of a file for the guard's mark runs on this machine's grep and prints the marked line whole, from a file of any size or bytes, nothing for a file with no mark, fails for a file it cannot read, and exits as absent where no file is; and a copy of a page is read whole, as over, or as absent",
    marked.status === 0 && marked.stdout === `${line}\n` && plain.status === 0 && plain.stdout === '' && big.status === 0 && big.stdout === `${line}\n`
      && unread.status !== 0 && unread.status !== R.PAGE_ABSENT && unread.stdout === ''
      && absent.status === R.PAGE_ABSENT && folder.status === R.PAGE_ABSENT && whole.status === 0 && whole.stdout === page && over.status === R.PAGE_OVER && over.stdout === '' && gone.status === R.PAGE_ABSENT,
    `marked=${got(marked)} plain=${got(plain)} big=${got(big)} unread=${got(unread)} absent=${got(absent)} folder=${got(folder)} whole=${got(whole)} over=${got(over)} gone=${got(gone)}`)
}
{
  // The same search, held to the cases the test world's stand in for it is held to
  // (tests/page-programs.fixture.ts): a mark is read wherever a meta tag names it, across line
  // ends, and what is printed is what the text route's own reading of a mark is made on.
  n++
  const h = home()
  const wrong = []
  for (const [i, c] of F.MARK_CASES.entries()) {
    const file = `${h}/case-${i}.html`
    writeFileSync(file, c.text)
    const r = run(R.marksArgv(file, F.MARK))
    const want = c.prints.map(p => `${p}\n`).join('')
    if (r.status !== 0 || r.stdout !== want) wrong.push(`${c.name}: ${r.status}:${JSON.stringify((r.stdout ?? '').slice(0, 200))}:${(r.stderr ?? '').trim().slice(0, 80)}`)
  }
  say(`the search of a file for the guard's mark prints, on this machine's grep, what each of the ${F.MARK_CASES.length} cases the test world's stand in is held to says it prints`, F.MARK_CASES.length >= 10 && wrong.length === 0, wrong.join(' | '))
}
{
  // The read of where paths really are, on this machine's own shell and disk, held to the cases the
  // test world's stand in is held to: a link is followed wherever in the path it stands, a step
  // back is taken from where the link points, and a path nothing is at comes back as it was sent.
  n++
  const b = realpathSync(home())
  for (const d of F.REAL_CASES.folders) mkdirSync(`${b}/${d}`, { recursive: true })
  for (const f of F.REAL_CASES.files) writeFileSync(`${b}/${f}`, 'x')
  for (const [name, to] of F.REAL_CASES.links) symlinkSync('fromBase' in to ? `${b}/${to.fromBase}` : to.beside, `${b}/${name}`)
  const r = run(R.realArgv(F.REAL_CASES.cases.map(([path]) => `${b}/${path}`)))
  const printed = (r.stdout ?? '').split('\n').slice(0, -1)
  const wrong = F.REAL_CASES.cases.map(([path, real], i) => (printed[i] !== undefined && R.plain(printed[i]) === `${b}/${real}` ? '' : `${path}: ${printed[i]}`)).filter(Boolean)
  say(`the read of where paths really are prints one line a path and, on this machine's shell and disk, where each of the ${F.REAL_CASES.cases.length} cases the test world's stand in is held to says it is`,
    r.status === 0 && printed.length === F.REAL_CASES.cases.length && wrong.length === 0, `status=${r.status} lines=${printed.length} stderr=${(r.stderr ?? '').trim().slice(0, 120)} wrong=${wrong.join(' | ')}`)
}
{
  n++
  const d = home()
  const T = Date.UTC(2026, 11, 21, 15, 0, 0)
  const DAY = 24 * 60 * 60 * 1000
  const line = (at, key, value) => JSON.stringify(lineOf('archived', at, 's1', false, { key, value }))
  const typed = [{ at: 'x', day: 'y', words: 'a ] bracket, a "quote" and a \\ slash' }]
  const kept = [
    line(T - 10 * DAY, 'owed:mid', { id: 'mid', parts: { header: 'On return', typed, wording: 2 }, offer: 'o1' }),
    line(T - 10 * DAY, 'owed:first', { parts: { typed, header: 'On return' } }),
    line(T - 10 * DAY, 'owed:last', { parts: { header: 'On return', typed: [] } }),
    line(T - 10 * DAY, 'resultAsked:only', { typed }),
    line(T - 364 * DAY, 'offer:clean', { id: 'clean', note: 'typed words are not a list here', typed: 'no' }),
  ]
  const old = line(T - 366 * DAY, 'offer:old', { id: 'old' })
  const junk = 'not a line of the guard at all'
  const file = `${d}/archive.jsonl`
  const aside = `${file}.pruning`
  const none = run(R.archivePruneArgv(d, T - R.ARCHIVE_KEEP_DAYS * DAY))
  const noneMade = existsSync(file)
  writeFileSync(file, [old, ...kept, junk].map(l => `${l}\n`).join(''))
  const first = run(R.archivePruneArgv(d, T - R.ARCHIVE_KEEP_DAYS * DAY))
  const after = text(file).split('\n').filter(Boolean)
  const read = after.slice(0, 5).map(l => { try { return JSON.parse(l) } catch { return { unread: l } } })
  const want = [
    { id: 'mid', parts: { header: 'On return', wording: 2 }, offer: 'o1' },
    { parts: { header: 'On return' } },
    { parts: { header: 'On return' } },
    {},
    { id: 'clean', note: 'typed words are not a list here', typed: 'no' },
  ]
  const values = JSON.stringify(read.map(l => l.value)) === JSON.stringify(want)
  const before = text(file)
  const ino = lstatSync(file).ino
  const second = run(R.archivePruneArgv(d, T - R.ARCHIVE_KEEP_DAYS * DAY))
  const untouched = text(file) === before && lstatSync(file).ino === ino
  writeFileSync(aside, [old, kept[0]].map(l => `${l}\n`).join(''))
  const third = run(R.archivePruneArgv(d, T - R.ARCHIVE_KEEP_DAYS * DAY))
  const carried = text(file).split('\n').filter(Boolean)
  say('the pruning of the archive file drops a line older than its keep that is not the line of an ended pass (which the last check here shows is kept), takes every list of typed words out of the lines it keeps and leaves them JSON, keeps a line it cannot date, prints how many lines it dropped or changed, leaves a file with nothing to prune untouched, makes no file where there is none, and carries a file left aside back in',
    R.ARCHIVE_KEEP_DAYS === 365 && none.status === 0 && none.stdout === '0\n' && !noneMade
      && first.status === 0 && first.stdout.trim() === '5' && after.length === 6 && values && after[4] === kept[4] && after[5] === junk && !after.includes(old) && !text(file).includes('bracket') && !existsSync(aside)
      && second.status === 0 && second.stdout === '0\n' && untouched
      && third.status === 0 && carried.length === 7 && !carried.includes(old) && !text(file).includes('bracket') && !existsSync(aside),
    `none=${none.status}:${none.stdout.trim()}:${noneMade} first=${first.status}:${first.stdout.trim()}:${(first.stderr ?? '').trim().slice(0, 200)} lines=${after.length} values=${values}:${JSON.stringify(read.map(l => l.value)).slice(0, 400)} second=${second.status}:${second.stdout.trim()}:${untouched} third=${third.status}:${carried.length}:${existsSync(aside)}`)
}
{
  n++
  const d = home()
  const T = Date.UTC(2026, 11, 21, 15, 0, 0)
  const line = (kind, key, value) => JSON.stringify(lineOf(kind, T, 's1', false, { key, value }))
  const file = `${d}/archive.jsonl`
  const absent = run(R.archiveEndedArgv(d))
  writeFileSync(file, [
    line('archived', 'pass:0a1b2c', { subject: '/w/app@12-faster-report', ended: { at: 'x', why: 'merged', pr: 34 } }),
    line('archived', 'pass:ffee00', { subject: '/w/app@13-live' }),
    line('archived', 'offer:o1', { id: 'o1', note: 'an offer that says "ended":{ in its words' }),
    line('swept', 'pass:123abc', { ended: { at: 'x' } }),
    line('archived', 'pass:77aa77', { subject: '/w/app@14-done', ended: { at: 'y', why: 'merged' } }),
  ].map(l => `${l}\n`).join(''))
  const found = run(R.archiveEndedArgv(d))
  say('the search of the archive file prints the key of each pass that had ended when it was moved out and of nothing else, and prints nothing where there is no file yet',
    absent.status === 0 && absent.stdout === '' && found.status === 0 && found.stdout === 'pass:0a1b2c\npass:77aa77\n',
    `absent=${absent.status}:${JSON.stringify(absent.stdout)} found=${found.status}:${JSON.stringify(found.stdout)}:${(found.stderr ?? '').trim().slice(0, 120)}`)
}
{
  n++
  const d = home()
  const T = Date.UTC(2026, 11, 21, 15, 0, 0)
  const file = `${d}/archive.jsonl`
  if (isRoot) unmeasured('the search of the archive file fails on a file it cannot read', 'running as root, which no file mode refuses')
  else {
    writeFileSync(file, `${JSON.stringify(lineOf('archived', T, 's1', false, { key: 'pass:0a1b2c', value: { subject: '/w/app@12-faster-report', ended: { at: 'x', why: 'merged', pr: 34 } } }))}\n`)
    const readable = run(R.archiveEndedArgv(d))
    chmodSync(file, 0o000)
    const shut = run(R.archiveEndedArgv(d))
    chmodSync(file, 0o600)
    say('the search of the archive file fails, with nothing printed, on a file it cannot read, though the same file read while it could be finds its ended pass',
      readable.status === 0 && readable.stdout === 'pass:0a1b2c\n' && shut.status !== 0 && shut.stdout === '',
      `readable=${readable.status}:${JSON.stringify(readable.stdout)} shut=${shut.status}:${JSON.stringify(shut.stdout)}`)
  }
}
{
  n++
  const d = home()
  const T = Date.UTC(2026, 11, 21, 15, 0, 0)
  const line = (key, value) => JSON.stringify(lineOf('archived', T, 's1', false, { key, value }))
  const file = `${d}/archive.jsonl`
  const aside = `${file}.pruning`
  const ended = (key) => `${line(key, { subject: `/w/app@${key}`, ended: { at: 'x', why: 'merged' } })}\n`
  writeFileSync(aside, ended('pass:0a1b2c'))
  const asideOnly = run(R.archiveEndedArgv(d))
  writeFileSync(file, ended('pass:77aa77'))
  const both = run(R.archiveEndedArgv(d))
  rmSync(aside)
  const shim = `${d}/shim`
  mkdirSync(shim)
  const grep = spawnSync('/bin/sh', ['-c', 'command -v grep'], { encoding: 'utf8' }).stdout.trim()
  writeFileSync(`${shim}/grep`, `#!/bin/sh\nmv "${file}" "${aside}" 2>/dev/null\nexec ${grep} "$@"\n`, { mode: 0o755 })
  const argv = R.archiveEndedArgv(d)
  const moved = spawnSync(argv[0], argv.slice(1), { encoding: 'utf8', env: { ...process.env, PATH: `${shim}:${process.env.PATH}` } })
  say('the search of the archive file finds an ended pass in the file a pruning moved aside where that is the only file, finds the passes of both files where there are both, and fails with nothing printed where the archive file is moved aside while it is searched',
    asideOnly.status === 0 && asideOnly.stdout === 'pass:0a1b2c\n' && both.status === 0 && both.stdout.split('\n').filter(Boolean).sort().join() === 'pass:0a1b2c,pass:77aa77' && existsSync(aside) && moved.status !== 0 && moved.stdout === '',
    `asideOnly=${asideOnly.status}:${JSON.stringify(asideOnly.stdout)} both=${both.status}:${JSON.stringify(both.stdout)} moved=${moved.status}:${JSON.stringify(moved.stdout)}:${existsSync(aside)}:${(moved.stderr ?? '').trim().slice(0, 160)}`)
}
{
  n++
  const d = home()
  const T = Date.UTC(2026, 11, 21, 15, 0, 0)
  const DAY = 24 * 60 * 60 * 1000
  const line = (at, key, value) => JSON.stringify(lineOf('archived', at, 's1', false, { key, value }))
  const file = `${d}/archive.jsonl`
  const endedOld = line(T - 800 * DAY, 'pass:0a1b2c', { subject: '/w/app@12-faster-report', ended: { at: 'x', why: 'merged', pr: 34 } })
  const liveOld = line(T - 800 * DAY, 'pass:ffee00', { subject: '/w/app@13-left-unused' })
  const offerOld = line(T - 800 * DAY, 'offer:o1', { id: 'o1' })
  const recent = line(T - 10 * DAY, 'offer:o2', { id: 'o2' })
  writeFileSync(file, [endedOld, liveOld, offerOld, recent].map(l => `${l}\n`).join(''))
  const pruned = run(R.archivePruneArgv(d, T - R.ARCHIVE_KEEP_DAYS * DAY))
  const after = text(file).split('\n').filter(Boolean)
  const found = run(R.archiveEndedArgv(d))
  say('the pruning of the archive file never drops the line of a pass that had ended, however old, still drops a line as old of a pass that had not ended and of an offer, and the search finds that ended pass afterwards',
    pruned.status === 0 && pruned.stdout.trim() === '2' && after.length === 2 && after[0] === endedOld && after[1] === recent && found.status === 0 && found.stdout === 'pass:0a1b2c\n',
    `pruned=${pruned.status}:${pruned.stdout.trim()}:${(pruned.stderr ?? '').trim().slice(0, 160)} lines=${after.length}:${after.map(l => l.slice(0, 90)).join(' | ')} found=${found.status}:${JSON.stringify(found.stdout)}`)
}
{
  n++
  const h = home()
  const d = `${h}/.claude-bigger-is-better`
  const none = run(R.offerLinesArgv(d, ['o1']))
  const made = tree(h)
  append(h, undefined, DECISIONS, { offer: 'o1', kindOfWork: 'bug fix' })
  append(h, undefined, DECISIONS, { offer: 'o10' })
  append(h, undefined, DECISIONS, { owed: 't1', question: 'the "offer":"o1" of last night' })
  append(h, undefined, DECISIONS, { offer: 'o1', replaces: 'o0' })
  append(h, undefined, DECISIONS, { offer: 'o2' })
  append(h, undefined, DECISIONS, { offer: 'o3' })
  const before = text(`${d}/${DECISIONS}`)
  const found = run(R.offerLinesArgv(d, ['o1']))
  const several = run(R.offerLinesArgv(d, ['o3', 'o9', 'o1']))
  const three = linesIn(several.stdout).lines.map(l => l.offer).join(',')
  const got = linesIn(found.stdout).lines.filter(l => l.offer === 'o1')
  const other = run(R.offerLinesArgv(d, ['o9']))
  const literal = run(R.offerLinesArgv(d, ['o.']))
  if (isRoot) unmeasured("the search for an offer's lines", 'running as root, which no file mode refuses')
  else {
    chmodSync(`${d}/${DECISIONS}`, 0o000)
    const refused = run(R.offerLinesArgv(d, ['o1']))
    chmodSync(`${d}/${DECISIONS}`, 0o644)
    say("the search for offers' lines hands back each line naming one of them and no other offer's, oldest first, for one offer or several in one call, nothing for a file not there or an offer never named, reads the id as plain text, changes nothing, and fails saying why on a file it cannot read",
      none.status === 0 && none.stdout === '' && made === '' && found.status === 0 && got.length === 2 && got[0].kindOfWork === 'bug fix' && got[1].replaces === 'o0' && !found.stdout.includes('"o10"') && several.status === 0 && three === 'o1,o1,o3' && other.status === 0 && other.stdout === '' && literal.status === 0 && literal.stdout === '' && text(`${d}/${DECISIONS}`) === before && refused.status !== 0 && refused.stdout === '' && refused.stderr.trim() !== '',
      `none=${none.status} "${none.stdout}" made=${made} several=${several.status}:${three} found=${found.status} got=${got.length} out=${found.stdout.slice(0, 300)} other=${other.status} "${other.stdout}" literal=${literal.status} "${literal.stdout.slice(0, 80)}" refused=${refused.status} "${(refused.stderr ?? '').trim().slice(0, 120)}"`)
  }
}
console.log(`DONE\t${n}`)
JS

out="$(node --experimental-strip-types --no-warnings "$TMP/run.mjs" "$ROOT/payload/mods/bigger-is-better/hooks/records.ts" "$TMP" "$ROOT/payload/mods/bigger-is-better/tests/page-programs.fixture.ts" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
  check "the record calls ran under node" "exit=$rc out=$out"
else
  seen=0
  while IFS=$'\t' read -r verdict name evidence; do
    case "$verdict" in
      PASS) seen=$((seen + 1)); check "$name" ok ;;
      FAIL) seen=$((seen + 1)); check "$name" "$evidence" ;;
      UNMEASURED) seen=$((seen + 1)); echo "SUITE-PART-UNMEASURED $name: $evidence" ;;
    esac
  done <<<"$out"
  done_line="$(printf '%s\n' "$out" | grep -c "^DONE	$EXPECTED\$")"
  # Judged by the count run against the count expected, so a check that never ran is a failure (L288).
  [ "$seen" -eq "$EXPECTED" ] && [ "$done_line" -eq 1 ] && check "all $EXPECTED checks ran" ok || check "all $EXPECTED checks ran" "$seen ran: $out"
fi

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
