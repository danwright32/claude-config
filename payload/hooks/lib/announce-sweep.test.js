'use strict';

const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');

const SWEEP = path.join(__dirname, 'announce-sweep.js');
const SCRATCH = fs.mkdtempSync(path.join(os.tmpdir(), 'announce-sweep-'));
const CHANNEL = 'C0123456789';
const POST = '@here\n**Handing a call back**\n\nYou can now hand a call back to the queue.';
const LABEL = 'changelog/announce';
const MERGED = '2026-12-09T00:54:59Z';

let passed = 0;
let failed = 0;
function check(cond, name, evidence) {
  if (cond) { passed++; return; }
  failed++;
  console.log('FAIL: ' + name + (evidence === undefined ? '' : ': ' + String(evidence).slice(0, 1200)));
}

const FAKE_GH = path.join(SCRATCH, 'gh');
fs.writeFileSync(FAKE_GH, [
  '#!/bin/bash',
  'if [ "$1" = auth ]; then',
  '  for login in "$@"; do :; done',
  '  if [ -f "$FAKE_DIR/signed-out-$login" ]; then echo "no oauth token found for $login" >&2; exit 1; fi',
  '  echo "token-of-$login"; exit 0',
  'fi',
  'printf "%s %s\\n" "${GH_TOKEN:-ACTIVE}" "$*" >> "$FAKE_DIR/asked.log"',
  'route="$2"; slug="${route#repos/}"; slug="${slug%%/issues*}"; page="${route##*page=}"',
  'base="$FAKE_DIR/${slug//\\//_}"',
  'if [ -f "$base.fail" ]; then cat "$base.fail" >&2; exit 1; fi',
  'if [ -f "$base.$page.json" ]; then cat "$base.$page.json"; else echo "[]"; fi',
  '',
].join('\n'), { mode: 0o755 });

function pull(n, more) {
  return Object.assign({
    number: n,
    labels: [{ name: LABEL }],
    body: 'Why.\n\n## Changelog\nAgents can hand a call back.\n\n## Announcement\n' + POST + '\n\n## Testing\nran it',
    pull_request: { merged_at: MERGED },
  }, more || {});
}

let cases = 0;
function world(repos, files, more, known) {
  const dir = path.join(SCRATCH, 'case-' + (++cases));
  fs.mkdirSync(path.join(dir, 'allowance'), { recursive: true });
  const config = path.join(dir, 'repos.json');
  if (repos) fs.writeFileSync(config, JSON.stringify({ repos: repos }));
  Object.keys(files || {}).forEach(function (k) {
    fs.writeFileSync(path.join(dir, k.replace('/', '_')), typeof files[k] === 'string' ? files[k] : JSON.stringify(files[k]));
  });
  const env = Object.assign({}, process.env);
  Object.keys(env).forEach(function (k) { if (k === 'GHA_RUN' || k.indexOf('GH_ALLOWANCE_') === 0) delete env[k]; });
  Object.assign(env, {
    HOME: dir, FAKE_DIR: dir, PENNIE_DEV_UPDATE_GH: FAKE_GH,
    GH_ALLOWANCE_STATE_DIR: path.join(dir, 'allowance'), GH_ALLOWANCE_RETRIES: '0',
  }, more || {});
  const r = spawnSync(process.execPath, [SWEEP, config], { encoding: 'utf8', env: env, timeout: 60000, maxBuffer: 64 * 1024 * 1024, input: known === undefined ? '' : typeof known === 'string' ? known : JSON.stringify(known) });
  let json = null;
  try { json = JSON.parse(r.stdout); } catch (e) { json = null; }
  const log = path.join(dir, 'asked.log');
  return {
    code: r.status,
    all: r.stdout + r.stderr,
    bytes: Buffer.byteLength(r.stdout),
    err: r.stderr,
    why: json ? json.why : null,
    more: json ? json.more : null,
    repos: json && Array.isArray(json.repos) ? json.repos : [],
    asked: fs.existsSync(log) ? fs.readFileSync(log, 'utf8').trim().split('\n') : [],
  };
}
const WIDGET = { name: 'Widget', repo: 'acme/widget', account: 'acme-bot', changelogFrom: '2026-10-03', announceChannel: CHANNEL };
const OTHER = { name: 'Other', repo: 'acme/other', account: 'other-bot', changelogFrom: '2026-10-03', announceChannel: CHANNEL };
const NONE = { why: null, pulls: [] };

{
  const r = world([WIDGET], { 'acme/widget.1.json': [pull(7), pull(8, { pull_request: { merged_at: null } }), { number: 9, labels: [{ name: LABEL }], body: 'an issue' }] });
  const repo = r.repos[0] || NONE;
  check(r.code === 0 && repo.repo === 'acme/widget' && repo.why === '', 'a repository that was read is given with no reason', r.all);
  check(repo.pulls.length === 1 && repo.pulls[0].pr === 7, 'only merged pull requests are given: not one closed unmerged, and not an issue', r.all);
  const p = repo.pulls[0] || { asked: {} };
  check(p.merged === Date.parse(MERGED) && p.asked.state === 'owed' && p.asked.channel === CHANNEL && p.asked.text === POST && String(p.asked.hash).length === 64,
    'each carries its merge time and the merge gate\'s own answer: its channel, wording and hash', JSON.stringify(p));
}
{
  const r = world([WIDGET, OTHER], {});
  check(r.asked.length === 2 && r.asked[0].indexOf('token-of-acme-bot ') === 0 && r.asked[1].indexOf('token-of-other-bot ') === 0,
    'each repository is read as the account its entry names', r.asked.join('\n'));
  check(r.asked.length === 2 && r.asked.every(function (a) { return /labels=changelog%2Fannounce/.test(a) && /state=closed/.test(a); }),
    'only closed pull requests carrying the announce label are asked for', r.asked.join('\n'));
  check(r.repos.length === 2 && r.repos.every(function (x) { return x.why === '' && x.pulls.length === 0; }), 'a repository holding none is read and gives none', r.all);
}
{
  const r = world([Object.assign({}, WIDGET, { managerUpdate: false })], { 'acme/widget.1.json': [pull(7)] });
  check((r.repos[0] || NONE).pulls.length === 1, 'an app left out of the managers\' update is still read for its announcements (R4)', r.all);
}
{
  const first = [];
  for (let n = 1; n <= 100; n++) first.push(pull(n));
  const r = world([WIDGET], { 'acme/widget.1.json': first, 'acme/widget.2.json': [pull(101)] });
  check((r.repos[0] || NONE).pulls.length === 101, 'every page is read, not only the first hundred', (r.repos[0] || NONE).pulls.length);
}
{
  const r = world([WIDGET, OTHER], { 'acme/widget.fail': 'gh: Not Found (HTTP 404)', 'acme/other.1.json': [pull(7)] });
  const bad = r.repos[0] || NONE;
  check(r.code === 0 && /HTTP 404/.test(bad.why) && bad.pulls.length === 0, 'a repository GitHub would not give says why, and is never given as holding none (R3)', r.all);
  check((r.repos[1] || NONE).why === '' && r.repos[1].pulls.length === 1, 'and the others are still read', r.all);
}
{
  const r = world([WIDGET], { 'signed-out-acme-bot': 'x' });
  check(/not signed in/.test((r.repos[0] || NONE).why) && r.asked.length === 0, 'an account with no token says so, and nothing is read as any other account (R3)', r.all);
}
[
  ['no list', '{"message":"odd"}'],
  ['an entry with no number', [{ labels: [], body: '', pull_request: { merged_at: MERGED } }]],
  ['a merge time that does not parse', [pull(7, { pull_request: { merged_at: 'soon' } })]],
  ['a pull request with no list of labels', [pull(7, { labels: null })]],
].forEach(function (c) {
  const r = world([WIDGET], { 'acme/widget.1.json': c[1] });
  const repo = r.repos[0] || NONE;
  check(Boolean(repo.why) && repo.pulls.length === 0, 'an answer holding ' + c[0] + ' is a read that failed, never none owed (R3)', r.all);
});
{
  const r = world(null, {});
  check(r.code === 0 && r.repos.length === 0 && /registry is not at/.test(r.why), 'a registry that is not there is said, never read as no repository (R3)', r.all);
}
{
  const r = world([{ name: 'Widget', repo: 'acme/widget', changelogFrom: '2026-10-03' }, { name: 'Odd', repo: 'not a slug', account: 'acme-bot' }], {});
  check(/account/.test((r.repos[0] || NONE).why) && /owner\/name/.test((r.repos[1] || NONE).why) && r.asked.length === 0,
    'an entry naming no account or no repository says so, and GitHub is not asked for it (R3)', r.all);
}
{
  const stopped = path.join(SCRATCH, 'stopped');
  fs.mkdirSync(stopped);
  fs.writeFileSync(path.join(stopped, 'gh-allowance-stop.sweep-stopped'), '9999999999\tthe core allowance has 300 of 5000 left this hour, under the floor of 500\n');
  const r = world([WIDGET], { 'acme/widget.1.json': [pull(7)] }, { GHA_RUN: 'sweep-stopped', GH_ALLOWANCE_STATE_DIR: stopped });
  check(r.asked.length === 0 && /STOPPED FOR THE GITHUB ALLOWANCE/.test((r.repos[0] || NONE).why),
    'under the allowance floor GitHub is not asked, and the repository says it was not read (R3)', r.all);
}

const numbersOf = function (r) { return JSON.stringify(r.repos.map(function (x) { return x.pulls.map(function (p) { return p.pr; }); })); };
const at = function (day) { return { pull_request: { merged_at: '2026-12-' + String(day).padStart(2, '0') + 'T00:00:00Z' } }; };
{
  const files = { 'acme/widget.1.json': [pull(7), pull(8), pull(9), pull(10, { labels: [] })] };
  const all = world([WIDGET], files);
  check(numbersOf(all) === '[[7,8,9]]' && all.more === 0, 'with nothing known every merge that owes one is given, and one that owes none is not', all.all);
  const some = world([WIDGET], files, {}, { held: ['acme/widget#7', 'acme/widget#9'], unread: [] });
  check(numbersOf(some) === '[[8]]' && some.more === 0 && some.repos[0].why === '', 'what the caller already holds is not given again', some.all);
  const asked = (some.repos[0] || NONE).pulls[0].asked;
  check(asked.text === POST && !('normalized' in asked) && some.all.split('Handing a call back').length === 2, 'each wording is given once', some.all);
  const mixed = world([Object.assign({}, WIDGET, { repo: 'Acme/Widget' })], { 'Acme/Widget.1.json': [pull(7)] }, {}, { held: ['acme/widget#7'], unread: [] });
  check(numbersOf(mixed) === '[[]]', 'a repository is one name in any case', mixed.all);
}
{
  const files = { 'acme/widget.1.json': [pull(7), pull(8, { body: 'No such section.' })] };
  const why = (world([WIDGET], files).repos[0].pulls[1] || { asked: {} }).asked.why;
  const r = world([WIDGET], files, {}, { held: [], unread: [{ id: 'acme/widget#7', why: 'the registry could not be read' }, { id: 'acme/widget#8', why: why }] });
  check(Boolean(why) && numbersOf(r) === '[[7]]', 'one kept unread is given once it reads, and not while it would be kept as it is', r.all);
  const now = world([WIDGET], files, {}, { held: [], unread: [{ id: 'acme/widget#8', why: 'another reason' }] });
  check(numbersOf(now) === '[[7,8]]', 'and given again when why it does not read has changed', now.all);
}
['not json', '[]', '{"held":"x","unread":[]}', '{"held":[7],"unread":[]}', '{"held":[],"unread":[{"id":"a"}]}'].forEach(function (known) {
  const r = world([WIDGET], { 'acme/widget.1.json': [pull(7)] }, {}, known);
  check(r.code === 2 && r.why === null && /already kept/.test(r.err) && r.asked.length === 0, 'what the caller holds that cannot be read is refused, never read as nothing held: ' + known, r.all);
});
{
  const LIMIT = 4194304;
  const long = 'Words for agents. '.repeat(3500);
  const big = function (n, day) { return pull(n, Object.assign({ body: '## Changelog\nx\n\n## Announcement\n@here ' + n + ' ' + long }, at(day))); };
  const files = { 'acme/widget.1.json': [], 'acme/other.1.json': [] };
  for (let n = 1; n <= 50; n++) { files['acme/widget.1.json'].push(big(n, 20)); files['acme/other.1.json'].push(big(n, 10)); }
  files['acme/widget.1.json'].push(pull(99, Object.assign({ body: 'No such section.' }, at(1))));
  const held = [];
  const unread = [{ id: 'acme/widget#99', why: 'an older reason' }];
  const reads = [];
  for (let i = 0; i < 6; i++) {
    const r = world([WIDGET, OTHER], files, {}, { held: held, unread: unread });
    reads.push(r);
    r.repos.forEach(function (x) { x.pulls.forEach(function (p) { if (p.asked.state === 'owed') held.push(x.repo + '#' + p.pr); else unread[0].why = p.asked.why; }); });
    if (!r.more) break;
  }
  const first = reads[0];
  check(first.code === 0 && first.bytes < LIMIT && first.bytes > LIMIT / 2 && first.more > 0, 'an answer past what the mod is given back is cut to what fits, and says how many are left', first.bytes + ' bytes, ' + first.more + ' more');
  check(first.repos[1].pulls.length === 50 && first.repos[0].pulls.every(function (p) { return p.pr !== 99; }), 'the oldest merges nothing is kept for come first, across repositories, and before any that would only be kept again', numbersOf(first));
  check(reads.length === 2 && reads[1].more === 0 && held.length === 100 && new Set(held).size === 100 && unread[0].why !== 'an older reason', 'and the next read goes on from there until each was given once', reads.map(function (r) { return r.more; }).join(',') + ' ' + held.length);
}

fs.rmSync(SCRATCH, { recursive: true, force: true });
console.log('SUITE-RESULT passed=' + passed + ' failed=' + failed);
process.exitCode = failed ? 1 : 0;
