'use strict';

const registry = require('./dev-update-registry.js');
const entries = require('./changelog-entry.js');
const github = require('./gh-account.js');

const PER_PAGE = 100;
const MAX_PAGES = 50;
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

function sweep(file) {
  const read = registry.readRegistry(file);
  if (read.state !== 'ok') return { why: read.why, repos: [] };
  const today = entries.localDay();
  return { why: '', repos: read.registry.repos.map(function (entry, i) { return readEntry(entry, i + 1, read, today); }) };
}

module.exports = { sweep: sweep };

if (require.main === module) process.stdout.write(JSON.stringify(sweep(process.argv[2])) + '\n');
