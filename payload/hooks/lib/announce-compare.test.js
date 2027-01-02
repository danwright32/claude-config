'use strict';
// Cases for announce-compare.js's judgement of a Slack draft of an announcement (claude-config#3667),
// and for its claimed wording check (claimedWording and the `claimed` command line): only the
// wording whose hash is on the pull request's latest `used` line in the record of announcements is drafted.
// The "found posted" half of that file keeps its cases in the dev update skill's suite
// (skills/pennie-dev-update/tests/scripts.test.js), which is where its command line lives.
//
// Run by test-announce-compare.sh, which passes on the tally printed at the end.

const path = require('path');
const childProcess = require('child_process');
const LIB = path.join(__dirname, 'announce-compare.js');
// Spelled out in the require, as changelog-entry.test.js spells its own, so the installer that
// copies a helper with the files it requires (lib/install-hook-libs.py) can read which file this is.
const compare = require(path.join(__dirname, 'announce-compare.js'));

let passed = 0;
let failed = 0;
const WY = path.join(__dirname, 'wall_yardstick.py');
function wallBegin(name) {
  const r = childProcess.spawnSync('python3', ['-B', WY, 'begin', name], { encoding: 'utf8', env: process.env });
  return { name, reading: r.status === 0 ? String(r.stdout).trim().split(' ') : null, err: r.stderr };
}
function wallWithin(started, ceiling, fault) {
  if (!started.reading || started.reading.length !== 2) return { ok: false, said: 'the yardstick could not begin: ' + started.err };
  const r = childProcess.spawnSync('python3', ['-B', WY, 'within', started.reading[0], started.reading[1], String(ceiling), String(fault)],
    { encoding: 'utf8', env: Object.assign({}, process.env, { WALL_YARDSTICK_NAME: started.name }) });
  const said = String(r.stdout).trim();
  if (r.status === 3) console.log('SUITE-PART-UNMEASURED ' + started.name + ': ' + said + ', a ceiling that reaches the ' + fault + ' s the fault it guards takes (claude-config#5677)');
  return { ok: r.status === 0 || r.status === 3, said: said || 'the yardstick could not judge it: exit ' + r.status + ' ' + r.stderr };
}
function check(ok, what, got) {
  if (ok) { passed++; return; }
  failed++;
  console.log('  FAIL: ' + what + (got === undefined ? '' : ': ' + String(got).slice(0, 400)));
}

const HY = String.fromCharCode(45);
const POST = '@here\n**Handing a call back**\n\nYou can now hand a call back to the queue & pick a reason.\n\n'
  + HY + ' Press Hand back\n' + HY + ' Read [the guide](https://example.com/guide?a=1)';
// What Slack answered a draft it kept, and one it did not (measured 2026-11-25, claude-config#3664):
// the first holds a draft_id, the second says "Draft created" and holds none.
const KEPT = { text: '{"result":"Draft created","draft_id":"Dr0123ABC","channel_link":"https://example.slack.com/archives/C0123456789"}' };
const NOT_KEPT = { text: '{"result":"Draft created","channel_link":"https://example.slack.com/archives/C0123456789"}' };

const judge = compare.judgeDraft;
check(typeof judge === 'function', 'announce-compare.js has no judgeDraft');

if (typeof judge === 'function') {
  let j = judge({ text: POST, message: POST, answer: KEPT });
  check(j.state === 'saved' && j.draftId === 'Dr0123ABC', 'a draft Slack kept, holding the recorded wording, is not judged saved with its id', JSON.stringify(j));

  // Words only: Slack's own marks, a blank line more or fewer, and its entity for & change nothing.
  const asSlack = '<!here>\n*Handing a call back*\nYou can now hand a call back to the queue &amp; pick a reason.\n\n\n'
    + '• Press Hand back\n• Read <https://example.com/guide?a=1|the guide>';
  j = judge({ text: POST, message: asSlack, answer: KEPT });
  check(j.state === 'saved', 'a draft that differs only in markup, bullets, blank lines and entities is not judged saved', JSON.stringify(j));

  // R8: one word changed, a line dropped, a line added: each is a draft that differs, never saved.
  j = judge({ text: POST, message: POST.replace('pick a reason', 'choose a reason'), answer: KEPT });
  check(j.state === 'differs' && j.draftId === 'Dr0123ABC' && /choose/.test(j.why) && /pick/.test(j.why), 'a draft with one word changed is not judged as differing, naming the word', JSON.stringify(j));
  j = judge({ text: POST, message: POST.split('\n').slice(0, -1).join('\n'), answer: KEPT });
  check(j.state === 'differs' && /ends/.test(j.why), 'a draft missing its last line is not judged as differing', JSON.stringify(j));
  j = judge({ text: POST, message: POST + '\nThanks all', answer: KEPT });
  check(j.state === 'differs' && /goes on/.test(j.why), 'a draft with a line added is not judged as differing', JSON.stringify(j));
  j = judge({ text: POST, message: 'Before that. ' + POST, answer: KEPT });
  check(j.state === 'differs', 'a draft with words put before the recorded wording is not judged as differing', JSON.stringify(j));

  [POST.replace('pick a reason', 'choose a reason'), POST.split('\n').slice(0, -1).join('\n'), POST + '\nThanks all'].forEach(function (message) {
    const k = judge({ text: POST, message: message, answer: KEPT });
    check((k.why.match(/the recorded wording/g) || []).length === 2 && !/approved/.test(k.why), 'a draft that differs is not said to differ from the recorded wording, or is said to differ from an approved one', JSON.stringify(k));
  });
  [{ message: POST, answer: KEPT }, { text: POST, answer: KEPT }, { text: '**', message: POST, answer: KEPT }].forEach(function (input) {
    let said = '';
    try { judge(input); } catch (e) { said = e.message; }
    check(/the recorded wording/.test(said) && !/approved/.test(said), 'a draft that cannot be judged is not said in terms of the recorded wording', JSON.stringify(said));
  });

  // No draft_id: Slack kept nothing, whatever its words say, and the wording is not even compared.
  j = judge({ text: POST, message: POST, answer: NOT_KEPT });
  check(j.state === 'not-kept' && /draft_id/.test(j.why) && /already waiting/.test(j.why), 'an answer holding no draft_id is not judged as nothing kept', JSON.stringify(j));
  j = judge({ text: POST, message: 'something else', answer: NOT_KEPT });
  check(j.state === 'not-kept', 'an answer holding no draft_id, beside a draft whose words differ, is not judged not kept', JSON.stringify(j));
  ['{"result":"Draft created","draft_id":null}', '{"result":"Draft created","draft_id":""}', 'Draft created'].forEach(function (text) {
    const k = judge({ text: POST, message: POST, answer: { text: text } });
    check(k.state === 'not-kept', 'an answer with an empty or null draft_id is not judged not kept (' + text + ')', JSON.stringify(k));
  });
  // The id is read wherever the answer carries it: plain words, or JSON inside a JSON string.
  j = judge({ text: POST, message: POST, answer: { text: 'Draft created. draft_id: Dr9' } });
  check(j.state === 'saved' && j.draftId === 'Dr9', 'a draft_id given in plain words is not read', JSON.stringify(j));
  j = judge({ text: POST, message: POST, answer: { text: JSON.stringify({ content: [{ type: 'text', text: '{"draft_id":"Dr7"}' }] }) } });
  check(j.state === 'saved' && j.draftId === 'Dr7', 'a draft_id inside a JSON string is not read', JSON.stringify(j));

  // Each error Slack's draft tool names has a sentence of its own, and none of them is a saved draft.
  const seen = {};
  ['attached_draft_exists', 'channel_not_found', 'not_in_channel', 'failed_to_create_draft', 'invalid_thread_ts', 'thread_not_found'].forEach(function (name) {
    const k = judge({ text: POST, message: POST, answer: { text: '{"ok":false,"error":"' + name + '"}', isError: true } });
    check(k.state === 'error' && k.error === name && k.why.indexOf(name) !== -1, name + ' is not judged as that error', JSON.stringify(k));
    check(!seen[k.why.replace(name, '')], name + ' shares its sentence with another error', k.why);
    seen[k.why.replace(name, '')] = true;
  });
  // An error names itself even beside a draft_id, and one that names nothing is still no saved draft.
  j = judge({ text: POST, message: POST, answer: { text: '{"ok":false,"error":"not_in_channel","draft_id":"Dr1"}' } });
  check(j.state === 'error' && j.error === 'not_in_channel', 'an answer naming an error beside a draft_id is not judged as that error', JSON.stringify(j));
  j = judge({ text: POST, message: POST, answer: { text: 'Something went wrong', isError: true } });
  check(j.state === 'error' && j.error === '' && /Something went wrong/.test(j.why), 'an answer marked as an error that names none is not judged an error, quoting it', JSON.stringify(j));
  j = judge({ text: POST, message: POST, answer: { text: '{"ok":false}' } });
  check(j.state === 'error', 'an answer saying ok false is not judged an error', JSON.stringify(j));

  // claude-config#3845: an answer saved exactly as the tool returned it is JSON, where each line break
  // of anything it echoes is a backslash and an n. Only the answer's draft_id and error are read from
  // it; the words compared are the message file's, which is the wording as gathered, never Slack's
  // answer. So an echoed post with escaped line breaks changes nothing, and nesting one level deeper
  // (the answer inside a JSON string, its quotes escaped) hides neither the id nor ok false.
  const echoed = JSON.stringify({ result: 'Draft created', draft_id: 'Dr0RAW01', channel_link: 'https://example.slack.com/archives/C0123456789', message: POST });
  check(/\\n/.test(echoed), 'the fixture echoes the post with each line break escaped, as a raw answer would', echoed);
  j = judge({ text: POST, message: POST, answer: { text: echoed } });
  check(j.state === 'saved' && j.draftId === 'Dr0RAW01', 'a raw answer echoing the post with escaped line breaks is not judged saved with its id', JSON.stringify(j));
  j = judge({ text: POST, message: POST.replace('pick a reason', 'choose a reason'), answer: { text: echoed } });
  check(j.state === 'differs', 'and the words judged are the message\'s, never the echo in the answer', JSON.stringify(j));
  j = judge({ text: POST, message: POST, answer: { text: JSON.stringify({ content: [{ type: 'text', text: '{"ok":false}' }] }) } });
  check(j.state === 'error', 'ok false inside a JSON string, its quotes escaped, is not judged an error', JSON.stringify(j));
  j = judge({ text: POST, message: POST, answer: { text: JSON.stringify({ content: [{ type: 'text', text: '{"ok":false,"error":"channel_not_found"}' }] }) } });
  check(j.state === 'error' && j.error === 'channel_not_found', 'an error named inside a JSON string is not judged as that error', JSON.stringify(j));

  // What cannot be judged is refused, never judged saved (L98): no wording, no draft text, no answer.
  [{ message: POST, answer: KEPT }, { text: '   ', message: POST, answer: KEPT }, { text: '**', message: POST, answer: KEPT },
    { text: POST, answer: KEPT }, { text: POST, message: POST }, { text: POST, message: POST, answer: {} }, null, 'x'].forEach(function (input) {
    let threw = '';
    try { judge(input); } catch (e) { threw = e.message; }
    check(threw !== '', 'an input that cannot be judged was judged', JSON.stringify(input));
  });
}

// The command line the is it live mod asks: `draft`, the input as JSON on
// standard input. Every judgement exits 0; an input that cannot be judged exits 2 with why.
function cli(args, input) {
  const r = childProcess.spawnSync(process.execPath, [LIB].concat(args), { input: input, encoding: 'utf8' });
  let json = null;
  try { json = JSON.parse(r.stdout); } catch (e) { json = null; }
  return { status: r.status, json: json, stderr: r.stderr };
}
let c = cli(['draft'], JSON.stringify({ text: POST, message: POST, answer: KEPT }));
check(c.status === 0 && c.json && c.json.state === 'saved' && c.json.draftId === 'Dr0123ABC', 'the draft command did not judge a kept draft saved', JSON.stringify(c));
c = cli(['draft'], JSON.stringify({ text: POST, message: POST, answer: NOT_KEPT }));
check(c.status === 0 && c.json && c.json.state === 'not-kept', 'the draft command did not exit 0 on a draft that was not kept', JSON.stringify(c));
c = cli(['draft'], JSON.stringify({ text: POST, message: POST, answer: { text: JSON.stringify({ result: 'Draft created', draft_id: 'Dr0RAW02', message: POST }) } }));
check(c.status === 0 && c.json && c.json.state === 'saved' && c.json.draftId === 'Dr0RAW02', 'the draft command did not judge a raw answer, its echoed line breaks escaped, saved (#3845)', JSON.stringify(c));
c = cli(['draft'], 'not json');
check(c.status === 2 && c.json === null && /could not be read as JSON/.test(c.stderr), 'the draft command judged an input that is not JSON', JSON.stringify(c));
c = cli(['draft'], JSON.stringify({ message: POST, answer: KEPT }));
check(c.status === 2 && c.json === null && /wording/.test(c.stderr), 'the draft command judged an input with no wording', JSON.stringify(c));
{
  const among = function (texts, message, answer, wanted) { return cli(['draft'], JSON.stringify({ texts: texts, message: message, answer: answer || KEPT, wanted: wanted })); };
  const other = function (n) { return '@here\n**Change ' + n + '**\n\nAnother change, number ' + n + '.'; };
  const many = [];
  for (let n = 0; n < 60; n++) many.push(other(n));
  let m = among(many.concat([POST], many), POST);
  check(m.status === 0 && m.json && m.json.state === 'saved' && m.json.draftId === 'Dr0123ABC' && m.json.match === 60, 'a draft is not judged against every wording in one run, naming the one it holds', JSON.stringify(m));
  m = among([POST, POST], POST);
  check(m.json && m.json.match === 0, 'a draft holding the words of two is not given to the first', JSON.stringify(m));
  m = among(many, POST);
  check(m.status === 0 && m.json && m.json.state === 'differs' && m.json.match === undefined && /none of the 60/.test(m.json.why), 'a draft holding the words of none is not said to differ from all of them', JSON.stringify(m));
  m = among([POST], POST.replace('pick a reason', 'choose a reason'));
  check(m.json && m.json.state === 'differs' && /choose/.test(m.json.why), 'a draft judged against one wording does not name where they part', JSON.stringify(m));
  m = among([POST].concat(many), POST.replace('pick a reason', 'choose a reason'), KEPT, 0);
  check(m.json && m.json.state === 'differs' && /first differ at word \d+/.test(m.json.why) && /choose/.test(m.json.why), 'a draft differing from the one wording it was due to hold does not say where they part, among others', JSON.stringify(m));
  m = among([POST].concat(many), many[3], KEPT, 0);
  check(m.json && m.json.state === 'saved' && m.json.match === 4, 'a draft holding another wording than the one it was due to hold is not given to that other', JSON.stringify(m));
  [1, -1, 0.5, '0', null].forEach(function (wanted) {
    const r = among([POST], POST, KEPT, wanted);
    check(r.status === 2 && r.json === null && /due to hold/.test(r.stderr), 'a wording it was due to hold that is not in the list was accepted', JSON.stringify([wanted, r]));
  });
  m = among(many, POST, NOT_KEPT);
  check(m.json && m.json.state === 'not-kept', 'a draft Slack did not keep is not judged that, whatever it is compared with', JSON.stringify(m));
  m = among(['**', POST], POST);
  check(m.json && m.json.state === 'saved' && m.json.match === 1, 'one wording with no words stops the others being compared', JSON.stringify(m));
  [[], ['**', ' '], [POST, 7], 'x'].forEach(function (texts) {
    const r = among(texts, POST);
    check(r.status === 2 && r.json === null && /wording/.test(r.stderr) && !/recorded wordings|approved/.test(r.stderr), 'a list of wordings that cannot be compared with was judged', JSON.stringify([texts, r]));
  });
}
c = cli([], '');
check(c.status === 2 && /Usage/.test(c.stderr), 'no command did not print the usage and exit 2', JSON.stringify(c));
c = cli(['constructor'], '');
check(c.status === 2 && /Usage/.test(c.stderr), 'a command nobody defined did not print the usage and exit 2', JSON.stringify(c));

// ---- R8: only the wording the pull request merged on is drafted (claimedWording) ----
// A pull request's description can be edited after its merge by a command no hook judges, so the
// block read then is drafted only when its hash is the one on that pull request's latest `used`
// line, which the merge gate wrote. The record here is a scratch one, under the system's
// temporary folder: the real record is never named, read or written by this suite.
const fs = require('fs');
const os = require('os');
const entry = require(path.join(__dirname, 'changelog-entry.js'));
const claimed = compare.claimedWording;
check(typeof claimed === 'function', 'announce-compare.js has no claimedWording');

if (typeof claimed === 'function') {
  const HASH = entry.announcementHash(POST);
  const OTHER = POST.replace('Press Hand back', 'Press Return call');
  const approvedLine = function (hash) { return { kind: 'approved', repo: 'acme/widget', hash: hash, at: '2026-11-25T10:00:00Z', session: 's1', picker: 'toolu_1' }; };
  const claimLine = function (hash, pr, repo) { return { kind: 'used', repo: repo || 'acme/widget', hash: hash, pr: pr, claim: true, closes: null, unread: null, at: '2026-11-25T10:05:00Z' }; };
  const listed = function (entries) { return { record: '/scratch/record.jsonl', entries: entries, why: '' }; };
  const ask = function (text, entries, more) { return claimed(Object.assign({ repo: 'acme/widget', pr: 7, text: text, listed: listed(entries) }, more || {})); };

  let v = ask(POST, [approvedLine(HASH), claimLine(HASH, 7)]);
  check(v.state === 'approved', 'the wording pull request 7 merged on is not judged approved', JSON.stringify(v));
  // One normalised form: line endings, spaces at line ends and blank lines change no hash.
  v = ask(POST.replace(/\n/g, '\r\n') + '  \n\n', [approvedLine(HASH), claimLine(HASH, 7)]);
  check(v.state === 'approved', 'the same wording with other line endings and blank lines is not judged approved', JSON.stringify(v));
  v = ask(POST, [approvedLine(HASH), claimLine(HASH, 7)], { repo: 'Acme/Widget' });
  check(v.state === 'approved', 'the repository named in another case is not the one the record names', JSON.stringify(v));

  v = ask(OTHER, [approvedLine(HASH), claimLine(HASH, 7)]);
  check(v.state === 'changed' && typeof v.why === 'string' && v.why !== '', 'wording changed by one word after the merge is not judged changed, with why', JSON.stringify(v));
  // An approval line from before #6204 counts for nothing: wording approved for the repository then, which this pull request never merged on, is still changed wording.
  v = ask(OTHER, [approvedLine(HASH), approvedLine(entry.announcementHash(OTHER)), claimLine(HASH, 7)]);
  check(v.state === 'changed', 'wording approved for the repository but never claimed by this pull request was judged approved', JSON.stringify(v));

  // No `used` line of this pull request reads as unread, never as the wording it merged on: another
  // pull request's line, an approval line from before #6204 that nobody used, and another repository's line.
  [
    ['another pull request claimed that wording', [approvedLine(HASH), claimLine(HASH, 8)]],
    ['the approval was never used', [approvedLine(HASH)]],
    ['the claim is another repository\'s', [approvedLine(HASH), claimLine(HASH, 7, 'acme/other')]],
    ['the record is empty', []],
    ['the claim line holds no hash', [{ kind: 'used', repo: 'acme/widget', pr: 7, claim: true }]],
  ].forEach(function (c) {
    const r = ask(POST, c[1]);
    check(r.state === 'unread' && /names no wording that pull request 7 of acme\/widget merged on/.test(r.why || ''), 'no claim by pull request 7 (' + c[0] + ') was not judged unread, saying the record names none', JSON.stringify(r));
  });

  const usedLine = function (hash, pr) { return { kind: 'used', repo: 'acme/widget', hash: hash, pr: pr, closes: [{ issue: 11, repo: 'acme/widget', milestone: null, milestone_number: null }], unread: null, at: '2027-01-01T10:05:00Z' }; };
  v = ask(POST, [usedLine(HASH, 7)]);
  check(v.state === 'approved', '#6204 the wording the gate recorded pull request 7 as merging on, with no approval on the record, is not the wording to draft', JSON.stringify(v));
  v = ask(OTHER, [usedLine(HASH, 7)]);
  check(v.state === 'changed', '#6204 wording changed after the gate recorded it was judged the wording to draft', JSON.stringify(v));
  v = ask(POST, [usedLine(HASH, 8)]);
  check(v.state === 'unread', '#6204 another pull request\'s line was read as this one\'s', JSON.stringify(v));
  v = ask(POST, [approvedLine(HASH), claimLine(HASH, 7), usedLine(HASH, 7)]);
  check(v.state === 'approved', '#6204 a record written before the approval was removed, a claim and then the issues it closes, no longer reads', JSON.stringify(v));
  // The latest line is the one it merged on: wording recorded for it earlier, then replaced, is changed.
  const LATER = entry.announcementHash(OTHER);
  v = ask(POST, [approvedLine(HASH), claimLine(HASH, 7), approvedLine(LATER), claimLine(LATER, 7)]);
  check(v.state === 'changed', 'wording the pull request claimed before its latest claim was judged approved', JSON.stringify(v));
  v = ask(OTHER, [approvedLine(HASH), claimLine(HASH, 7), approvedLine(LATER), claimLine(LATER, 7)]);
  check(v.state === 'approved', 'the wording of the pull request\'s latest claim is not judged approved', JSON.stringify(v));

  // A record that could not be read is unread with the reason it gave, never an empty record.
  v = claimed({ repo: 'acme/widget', pr: 7, text: POST, listed: { record: '/scratch/record.jsonl', entries: null, why: 'the record could not be read (PermissionError)' } });
  check(v.state === 'unread' && /PermissionError/.test(v.why || ''), 'a record that could not be read is not judged unread with its reason', JSON.stringify(v));
  [undefined, null, 'x', {}, { entries: 'no' }].forEach(function (bad) {
    const r = claimed({ repo: 'acme/widget', pr: 7, text: POST, listed: bad });
    check(r.state === 'unread' && typeof r.why === 'string' && r.why !== '', 'a listing that is no list of the record was not judged unread, with why', JSON.stringify([bad, r]));
  });

  // What cannot be asked throws: never a verdict about nothing (L98).
  [
    { repo: 'acme/widget', pr: 7, text: ' \n ', listed: listed([]) },
    { repo: 'acme/widget', pr: 7, listed: listed([]) },
    { repo: 'acme/widget', pr: 0, text: POST, listed: listed([]) },
    { repo: 'acme/widget', pr: '7', text: POST, listed: listed([]) },
    { repo: 'widget', pr: 7, text: POST, listed: listed([]) },
    null,
  ].forEach(function (input) {
    let threw = '';
    try { claimed(input); } catch (e) { threw = e.message; }
    check(threw !== '', 'a question that cannot be asked was answered', JSON.stringify(input));
  });

  // The command line, against a scratch record read through the approval library's own `list`.
  const T = fs.mkdtempSync(path.join(os.tmpdir(), 'announce-claimed-'));
  const RECORD = path.join(T, 'approvals', 'record.jsonl');
  const env = Object.assign({}, process.env, { ANNOUNCE_APPROVALS_DIR: path.join(T, 'approvals') });
  const claimedCli = function (args, input) {
    const r = childProcess.spawnSync(process.execPath, [LIB, 'claimed'].concat(args), { input: input, encoding: 'utf8', env: env });
    let json = null;
    try { json = JSON.parse(r.stdout); } catch (e) { json = null; }
    return { status: r.status, json: json, stderr: r.stderr };
  };
  try {
    // No record at all: nothing claimed, and asking made none (the question only reads).
    let k = claimedCli(['--repo', 'acme/widget', '--pr', '7'], POST);
    check(k.status === 0 && k.json && k.json.state === 'unread' && /names no wording that pull request 7 of acme\/widget merged on/.test(k.json.why), 'with no record the command did not answer unread', JSON.stringify(k));
    check(!fs.existsSync(path.join(T, 'approvals')), 'asking whether wording was claimed made the record\'s folder');

    fs.mkdirSync(path.join(T, 'approvals'));
    const lines = [approvedLine(HASH), claimLine(HASH, 7)].map(function (l) { return JSON.stringify(l); }).join('\n') + '\n';
    fs.writeFileSync(RECORD, lines);
    k = claimedCli(['--repo', 'acme/widget', '--pr', '7'], POST);
    check(k.status === 0 && k.json && k.json.state === 'approved', 'the command did not judge the claimed wording approved', JSON.stringify(k));
    k = claimedCli(['--repo', 'acme/widget', '--pr', '7'], OTHER);
    check(k.status === 0 && k.json && k.json.state === 'changed', 'the command did not exit 0 judging changed wording changed', JSON.stringify(k));
    k = claimedCli(['--repo', 'acme/widget', '--pr', '8'], POST);
    check(k.status === 0 && k.json && k.json.state === 'unread', 'the command judged a pull request with no claim as something other than unread', JSON.stringify(k));
    check(fs.readFileSync(RECORD, 'utf8') === lines, 'asking whether wording was claimed changed the record');

    // A record that cannot be read: said as that, with the library's own reason.
    fs.rmSync(RECORD);
    fs.mkdirSync(RECORD);
    k = claimedCli(['--repo', 'acme/widget', '--pr', '7'], POST);
    check(k.status === 0 && k.json && k.json.state === 'unread' && /could not be read/.test(k.json.why) && !/names no wording that pull request 7 of acme\/widget merged on/.test(k.json.why), 'a record that cannot be read was not answered unread with why', JSON.stringify(k));

    k = claimedCli(['--repo', 'acme/widget'], POST);
    check(k.status === 2 && k.json === null && /Usage/.test(k.stderr), 'the command answered with no pull request named', JSON.stringify(k));
    k = claimedCli(['--repo', 'acme/widget', '--pr', '7'], '  \n');
    check(k.status === 2 && k.json === null && /wording/.test(k.stderr), 'the command answered for wording that says nothing', JSON.stringify(k));

    // A caller with less time than the listing's own 15 seconds says how long it has (a press of a
    // button is cut off at 10), so the listing gives up first and the answer is its own: unread, with why (L842).
    fs.rmSync(RECORD, { recursive: true });
    fs.writeFileSync(RECORD, lines);
    k = claimedCli(['--repo', 'acme/widget', '--pr', '7', '--within-ms', '4000'], POST);
    check(k.status === 0 && k.json && k.json.state === 'approved', 'the command given a time to answer within did not judge the claimed wording approved', JSON.stringify(k));
    ['abc', '0', '99', '15001', ''].forEach(function (ms) {
      k = claimedCli(['--repo', 'acme/widget', '--pr', '7', '--within-ms', ms], POST);
      check(k.status === 2 && k.json === null && /Usage/.test(k.stderr), 'the command answered with a time to answer within that is not 100 to 15000 ms', ms + ' ' + JSON.stringify(k));
    });
    // A listing that does not answer: a python3 that only waits, first on PATH.
    const slow = path.join(T, 'slow bin');
    fs.mkdirSync(slow);
    fs.writeFileSync(path.join(slow, 'python3'), '#!/bin/sh\nexec sleep 30\n', { mode: 0o755 });
    const slowEnv = Object.assign({}, env, { PATH: slow + path.delimiter + process.env.PATH });
    const began = wallBegin('claimed-listing-unanswered');
    const r = childProcess.spawnSync(process.execPath, [LIB, 'claimed', '--repo', 'acme/widget', '--pr', '7', '--within-ms', '300'], { input: POST, encoding: 'utf8', env: slowEnv });
    const took = wallWithin(began, 12, 15);
    let slowJson = null;
    try { slowJson = JSON.parse(r.stdout); } catch (e) { slowJson = null; }
    check(r.status === 0 && slowJson && slowJson.state === 'unread' && /did not answer within 300 ms/.test(slowJson.why), 'a listing that did not answer in the time given was not answered unread, saying so', JSON.stringify({ status: r.status, out: r.stdout, err: r.stderr }));
    check(took.ok, 'the listing was waited on past the time given, as long as its own 15 seconds', took.said);

    // A record the size of the one measured on 2026-12-08 (claude-config#4723): about 10,000 lines
    // of about 335 bytes, 13 of them about announcements and the rest picker notes. Its whole
    // listing is past the 1 MB a child's output gets by default, so the check asks for one pull
    // request's lines only. Every name in it is invented.
    const BIG = path.join(T, 'big');
    fs.mkdirSync(BIG);
    const bigEnv = Object.assign({}, process.env, { ANNOUNCE_APPROVALS_DIR: BIG });
    const pad = function (line, size) {
      const text = JSON.stringify(line);
      return text.length >= size ? line : Object.assign({}, line, { padding: 'x'.repeat(size - text.length - 13) });
    };
    const big = [
      Object.assign(approvedLine(HASH), { file: '/private/tmp/someone/scratch/announce-7.md', answered: '2026-11-25T10:00:00Z' }),
      claimLine(HASH, 7),
      { kind: 'used', repo: 'acme/widget', hash: HASH, pr: 7, closes: [{ issue: 12, milestone: null }], unread: null, at: '2026-11-25T10:06:00Z' },
    ];
    for (let n = 0; n < 10; n++) {
      const other = 'example-org/tool-' + n;
      const h = String(n).repeat(64).slice(0, 64);
      big.push(n % 2 === 0 ? { kind: 'approved', repo: other, hash: h, at: '2026-11-26T10:00:00Z', session: 's' + n, picker: 'toolu_a' + n, file: '/private/tmp/someone/scratch/a' + n + '.md' } : claimLine(h, 7, other));
    }
    for (let n = 0; big.length < 10000; n++) {
      big.push({ kind: n % 2 === 0 ? 'answered' : 'settled', session: 'session-' + n, transcript: '/private/tmp/someone/.claude/projects/invented/session-' + n + '.jsonl', picker: 'toolu_' + n, held: true, at: '2026-12-01T10:00:00Z' });
    }
    // The approvals spread through the notes, as they are in a record written over weeks.
    const announced = big.slice(0, 13);
    const notes = big.slice(13);
    const ordered = [];
    notes.forEach(function (line, i) { ordered.push(line); if (i % 700 === 0 && announced.length) ordered.push(announced.shift()); });
    announced.forEach(function (line) { ordered.push(line); });
    const bigText = ordered.map(function (l) { return JSON.stringify(pad(l, 335)); }).join('\n') + '\n';
    fs.writeFileSync(path.join(BIG, 'record.jsonl'), bigText);
    check(ordered.length === 10000 && bigText.length > 3200000, 'the large record is not the size of the one measured', ordered.length + ' lines, ' + bigText.length + ' bytes');

    const bigClaimed = childProcess.spawnSync(process.execPath, [LIB, 'claimed', '--repo', 'acme/widget', '--pr', '7'], { input: POST, encoding: 'utf8', env: bigEnv });
    let bigJson = null;
    try { bigJson = JSON.parse(bigClaimed.stdout); } catch (e) { bigJson = null; }
    check(bigClaimed.status === 0 && bigJson && bigJson.state === 'approved', 'the claimed wording on a record of 3.4 MB was not judged approved', JSON.stringify({ status: bigClaimed.status, out: bigClaimed.stdout, err: bigClaimed.stderr }));

    // The draft that check lets through is still counted as the post it merged on, by the same judgement.
    const judged = childProcess.spawnSync(process.execPath, [LIB, 'draft'], { input: JSON.stringify({ text: POST, message: POST, answer: KEPT }), encoding: 'utf8', env: bigEnv });
    check(/"state":"saved"/.test(judged.stdout), 'a draft of the post the pull request merged on was not counted as saved', judged.stdout + judged.stderr);

    // What the check reads: one pull request's lines, a few hundred bytes, however large the record.
    const APPROVAL = path.join(__dirname, 'announce-approval.py');
    const scoped = childProcess.spawnSync('python3', ['-B', APPROVAL, 'list', '--repo', 'acme/widget', '--pr', '7'], { encoding: 'utf8', env: bigEnv, maxBuffer: 64 * 1024 * 1024 });
    let scopedJson = null;
    try { scopedJson = JSON.parse(scoped.stdout); } catch (e) { scopedJson = null; }
    const scopedOk = scopedJson && Array.isArray(scopedJson.entries) && scopedJson.entries.length === 2
      && scopedJson.entries.every(function (e) { return e.repo === 'acme/widget' && e.pr === 7; });
    check(scoped.status === 0 && scopedOk, 'the scoped listing held lines of another repository or pull request', scoped.stdout.slice(0, 300) + scoped.stderr);
    check(Buffer.byteLength(scoped.stdout) < 4096, 'the scoped listing of one pull request is not a few hundred bytes', Buffer.byteLength(scoped.stdout) + ' bytes');
    const whole = childProcess.spawnSync('python3', ['-B', APPROVAL, 'list'], { encoding: 'utf8', env: bigEnv, maxBuffer: 64 * 1024 * 1024 });
    let wholeCount = -1;
    try { wholeCount = JSON.parse(whole.stdout).entries.length; } catch (e) { wholeCount = -1; }
    check(whole.status === 0 && wholeCount === 10000, 'the whole listing no longer holds every line of the record', wholeCount);

    // A listing that fails says where the wording each announcement merged on is recorded, by its
    // hash, so the record can be found though nothing was drafted.
    const broken = path.join(T, 'broken bin');
    fs.mkdirSync(broken);
    fs.writeFileSync(path.join(broken, 'python3'), '#!/bin/sh\nexit 1\n', { mode: 0o755 });
    const failedWhy = function (extra) {
      const r = childProcess.spawnSync(process.execPath, [LIB, 'claimed', '--repo', 'acme/widget', '--pr', '7'], { input: POST, encoding: 'utf8', env: Object.assign({}, bigEnv, { PATH: broken + path.delimiter + process.env.PATH }, extra) });
      let j = null;
      try { j = JSON.parse(r.stdout); } catch (e) { j = null; }
      return { status: r.status, json: j, err: r.stderr };
    };
    let f = failedWhy({});
    check(f.status === 0 && f.json && f.json.state === 'unread' && /could not be listed/.test(f.json.why) && f.json.why.indexOf(path.join(BIG, 'record.jsonl')) !== -1 && /keeps the wording each one merged on/.test(f.json.why),
      'a listing that failed did not name the file where the wording each announcement merged on is kept', JSON.stringify(f));
    // With no folder named for the tests, the record is where the library itself keeps it.
    const home = path.join(T, 'claude home');
    const homeEnv = { ANNOUNCE_APPROVALS_DIR: '', CLAUDE_HOME: home };
    f = failedWhy(homeEnv);
    const libraryRecord = childProcess.spawnSync('python3', ['-B', APPROVAL, 'list', '--repo', 'acme/widget', '--pr', '7'], { encoding: 'utf8', env: Object.assign({}, process.env, homeEnv) });
    let libraryPath = '';
    try { libraryPath = JSON.parse(libraryRecord.stdout).record; } catch (e) { libraryPath = ''; }
    check(libraryPath !== '' && f.json && f.json.why.indexOf(libraryPath) !== -1, 'a failed listing named a record other than the one the library reads', libraryPath + ' ' + JSON.stringify(f));

    // An answer larger than the listing may hold is said as that, in its own words.
    const flood = path.join(T, 'flood bin');
    fs.mkdirSync(flood);
    fs.writeFileSync(path.join(flood, 'python3'), '#!/bin/sh\nexec head -c 100000000 /dev/zero\n', { mode: 0o755 });
    const flooded = childProcess.spawnSync(process.execPath, [LIB, 'claimed', '--repo', 'acme/widget', '--pr', '7'], { input: POST, encoding: 'utf8', env: Object.assign({}, bigEnv, { PATH: flood + path.delimiter + process.env.PATH }) });
    let floodJson = null;
    try { floodJson = JSON.parse(flooded.stdout); } catch (e) { floodJson = null; }
    check(floodJson && floodJson.state === 'unread' && /larger than [0-9,]+ bytes/.test(floodJson.why) && !/ENOBUFS/.test(floodJson.why), 'a listing whose answer was too large was not said as that', JSON.stringify({ out: flooded.stdout, err: flooded.stderr }));
  } finally {
    fs.rmSync(T, { recursive: true, force: true });
  }
}

console.log('  ' + passed + ' passed, ' + failed + ' failed');
console.log('SUITE-RESULT passed=' + passed + ' failed=' + failed);
process.exit(failed === 0 ? 0 : 1);
