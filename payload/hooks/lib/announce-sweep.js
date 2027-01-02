'use strict';

const registry = require('./dev-update-registry.js');
const entries = require('./changelog-entry.js');
const github = require('./gh-account.js');

const PER_PAGE = 100;
const MAX_PAGES = 50;
const ANSWER_BYTES = 4000000;
const ISO_INSTANT = /^\d{4}-\d{2}-\d{2}T/;

function oddAnswer(slug, what) {
  return new github.Unreachable('GitHub\'s list of announced pull requests in ' + slug + ' held ' + what);
}

function mergedAnnouncements(as, slug, read, today) {
  const found = [];
  for (let page = 1; page <= MAX_PAGES; page++) {
    const batch = github.gh(as, 'repos/' + slug + '/issues?labels=' + encodeURIComponent('changelog/announce')
      + '&state=closed&sort=created&direction=asc&per_page=' + PER_PAGE + '&page=' + page);
    if (!Array.isArray(batch)) throw oddAnswer(slug, 'no list on page ' + page);
    batch.forEach(function (item) {
      if (!item || typeof item !== 'object') throw oddAnswer(slug, 'an entry that is not one');
      if (!item.pull_request || !item.pull_request.merged_at) return;
      const number = item.number;
      const mergedAt = item.pull_request.merged_at;
      if (!Number.isInteger(number)) throw oddAnswer(slug, 'a pull request with no number');
      if (!ISO_INSTANT.test(mergedAt) || Number.isNaN(Date.parse(mergedAt))) {
        throw oddAnswer(slug, 'pull request ' + number + ' with a merge time that does not parse (' + JSON.stringify(mergedAt) + ')');
      }
      if (!Array.isArray(item.labels)) throw oddAnswer(slug, 'pull request ' + number + ' with no list of labels');
      found.push({
        pr: number,
        merged: Date.parse(mergedAt),
        asked: entries.announcementOwed({ labels: item.labels, body: item.body || '' }, read, slug, today),
      });
    });
    if (batch.length < PER_PAGE) return found;
  }
  throw oddAnswer(slug, 'more than the ' + (MAX_PAGES * PER_PAGE) + ' this reads');
}

function readEntry(entry, position, read, today) {
  const repo = entry && typeof entry.repo === 'string' ? entry.repo : '';
  const named = repo || 'entry ' + position + ' of the dev update registry';
  try {
    if (!github.SLUG.test(repo)) {
      throw new github.Refusal(named + ' has a repo in the dev update registry that is not owner/name');
    }
    if (typeof entry.account !== 'string' || !github.LOGIN.test(entry.account)) {
      throw new github.Refusal(named + ' names no GitHub account to read it as in the dev update registry');
    }
    return { repo: repo, why: '', pulls: mergedAnnouncements(github.readAs(entry.account, repo), repo, read, today) };
  } catch (e) {
    if (!(e instanceof github.Refusal) && !(e instanceof github.Unreachable)) throw e;
    return { repo: named, why: e.message, pulls: [] };
  }
}

function knownFrom(text) {
  if (!text.trim()) return { held: new Set(), unread: new Map() };
  const isText = function (v) { return typeof v === 'string'; };
  let given = null;
  try { given = JSON.parse(text); } catch (e) { given = null; }
  if (!given || !Array.isArray(given.held) || !given.held.every(isText) || !Array.isArray(given.unread)
    || !given.unread.every(function (u) { return u && isText(u.id) && isText(u.why); })) {
    throw new Error('the announcements already kept were not given as {held: [id], unread: [{id, why}]}, so which are new could not be told');
  }
  return { held: new Set(given.held), unread: new Map(given.unread.map(function (u) { return [u.id, u.why.trim()]; })) };
}

function wantedOf(read, known) {
  const id = read.repo.toLowerCase() + '#';
  const wanted = [];
  read.pulls.forEach(function (p) {
    const asked = p.asked;
    if (asked.state === 'none' || known.held.has(id + p.pr)) return;
    const before = known.unread.get(id + p.pr);
    if (asked.state === 'unknown' && before === asked.why.trim()) return;
    wanted.push({
      isKept: before !== undefined,
      pull: { pr: p.pr, merged: p.merged, asked: { state: asked.state, channel: asked.channel, text: asked.text, hash: asked.hash, why: asked.why } },
    });
  });
  return wanted;
}

function oldestThatFit(reads, known) {
  const repos = reads.map(function (read) { return { repo: read.repo, why: read.why, pulls: [] }; });
  const wanted = [];
  reads.forEach(function (read, i) {
    wantedOf(read, known).forEach(function (w) { wanted.push(Object.assign(w, { into: repos[i] })); });
  });
  wanted.sort(function (a, b) { return Number(a.isKept) - Number(b.isKept) || a.pull.merged - b.pull.merged; });
  let bytes = Buffer.byteLength(JSON.stringify(repos));
  let given = 0;
  while (given < wanted.length) {
    bytes += Buffer.byteLength(JSON.stringify(wanted[given].pull)) + 1;
    if (given > 0 && bytes > ANSWER_BYTES) break;
    wanted[given].into.pulls.push(wanted[given].pull);
    given++;
  }
  return { repos: repos, more: wanted.length - given };
}

function sweep(file, known) {
  const read = registry.readRegistry(file);
  if (read.state !== 'ok') return { why: read.why, repos: [], more: 0 };
  const today = entries.localDay();
  const reads = read.registry.repos.map(function (entry, i) { return readEntry(entry, i + 1, read, today); });
  return Object.assign({ why: '' }, oldestThatFit(reads, known || knownFrom('')));
}

module.exports = { sweep: sweep };

if (require.main === module) {
  let known;
  try { known = knownFrom(process.stdin.isTTY ? '' : require('fs').readFileSync(0, 'utf8')); }
  catch (e) {
    process.stderr.write('Nothing was read: ' + e.message + '\n');
    process.exit(2);
  }
  process.stdout.write(JSON.stringify(sweep(process.argv[2], known)) + '\n');
}
