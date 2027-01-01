'use strict';
//
// The /pennie-dev-update registry: where it lives on a Mac, and the one reader of it
// (claude-config#1526).
//
// The registry lists this Mac's work repositories, the GitHub account that reads each one, how each
// one deploys, and the date each one's changelog records start. The manager update covers every one
// of them but those whose entry says managerUpdate false. It names WORK repositories, and this repository is public, so it is never tracked here. It is a file each Mac
// keeps for itself, named *.local.json, which claude-sync treats as one Mac's own file at any depth
// (LOCAL_FILE_GLOBS): a send never carries it and an apply never deletes it.
//
// It used to be the tracked payload/skills/pennie-dev-update/repos.json. claude-sync moves an
// installed copy of that file to this name before its mirror runs (MOVED_TO_LOCAL there), so a Mac
// that held the shared copy keeps its registry through the change.
//
// ONE home and ONE reader, asked by everything that reads it: the skill's gather.js and
// lint-post.js, and the merge gate hooks/require-changelog-tag.sh, which asks through this file's
// command line (`node dev-update-registry.js path|state <file>`). Two spellings of the path are two
// files the first time only one is moved (L83).
//
// The path is built from the HOME directory, never from where this file sits: the skill also runs
// from this repository's checkout, and a registry looked for beside the code there would be a file
// in the public repository's working tree.

const fs = require('fs');
const os = require('os');
const path = require('path');

const SKILL_DIR = path.join('.claude', 'skills', 'pennie-dev-update');
const FILE_NAME = 'repos.local.json';

function registryPath(home) {
  return path.join(home || os.homedir(), SKILL_DIR, FILE_NAME);
}

// What a person needs in front of them when the file is not there: where it goes, what it holds,
// and the deliberate way to gate nothing. Written once, here, so the gate and the skill say the
// same thing (L11).
function missingWhy(file) {
  return 'The dev update registry is not at ' + file + '. It is a file this Mac keeps for itself and '
    + 'is never sent to the shared config, because it names work repositories. Create it holding a '
    + 'JSON object with a "repos" list, one entry per work repository, each '
    + 'giving the product name (name), the repository as owner/name (repo), the GitHub account that '
    + 'reads it (account), how it deploys (deployRecord), and the date its changelog records start '
    + '(changelogFrom); managerUpdate false on an entry leaves it out of the managers\' update. The skill\'s SKILL.md, under "The registry", shows an entry. To gate no '
    + 'repository on this Mac on purpose, write {"repos": []} in it.';
}

// The file, read and judged once. `state` is ok, missing or unreadable, and never anything else:
// a registry that exists and cannot be read is not one nobody wrote (L11, L98).
function readRegistry(file) {
  const where = file || registryPath();
  let text;
  try { text = fs.readFileSync(where, 'utf8'); }
  catch (e) {
    if (e.code === 'ENOENT') return { state: 'missing', file: where, why: missingWhy(where) };
    return { state: 'unreadable', file: where, why: 'The dev update registry at ' + where + ' could not be read (' + (e.code || e.message) + ').' };
  }
  let registry;
  try { registry = JSON.parse(text); }
  catch (e) {
    return { state: 'unreadable', file: where, why: 'The dev update registry at ' + where + ' is not valid JSON (' + e.message + ').' };
  }
  if (!registry || typeof registry !== 'object' || !Array.isArray(registry.repos)) {
    return { state: 'unreadable', file: where, why: 'The dev update registry at ' + where + ' does not hold a "repos" list.' };
  }
  return { state: 'ok', file: where, registry: registry };
}

// The Slack channel the dev update's draft is saved to (claude-config#2564), recorded in the
// registry as `slackChannel`, a channel id. It lives here, not in the skill, because the channel is
// a work name and this repository is public. A missing or malformed one gives no channel and says
// why, so the skill skips the draft rather than searching Slack for one or guessing (L11). Only an
// id is accepted: a draft tool given a name like #updates can land somewhere else, or nowhere.
const CHANNEL_ID = /^[CG][A-Z0-9]{8,}$/;
function readChannel(file) {
  const got = readRegistry(file);
  if (got.state !== 'ok') return { state: got.state, file: got.file, why: got.why, channel: '' };
  const value = got.registry.slackChannel;
  if (value === undefined || value === null || value === '') {
    return { state: 'ok', file: got.file, channel: '',
      why: 'The dev update registry at ' + got.file + ' records no slackChannel, so there is no channel '
        + 'to save the Slack draft to. Add "slackChannel": "<channel id>" to it, the id of the channel '
        + 'the updates are posted in (in Slack, the channel\'s details, at the bottom).' };
  }
  if (typeof value !== 'string' || !CHANNEL_ID.test(value)) {
    return { state: 'ok', file: got.file, channel: '',
      why: 'The slackChannel in the dev update registry at ' + got.file + ' is ' + JSON.stringify(value)
        + ', which is not a Slack channel id (C or G followed by capital letters and digits).' };
  }
  return { state: 'ok', file: got.file, why: '', channel: value };
}

// The Slack channel one repository's announcements for agents are drafted in (claude-config#3665),
// recorded on that repository's OWN entry as `announceChannel`, a channel id. It is per repository
// where slackChannel is one for the file, because only an app whose entry names one uses the
// changelog/announce label at all: the merge gate refuses that label everywhere else. The id is a
// work name, so it lives here and never in the public repository.
//
// Three answers, kept apart (L11, L98): a channel id; none named (`channel` empty, `bad` false); and
// one present that is not a channel id (`bad`), which is a config error and must never read as none
// named, or a typo would switch the label off with nothing said. This is the ONE judge of the key:
// the merge gate (repoScope in changelog-entry.js), the command line below and the skill all ask it.
function announceChannelOf(entry) {
  const value = entry && typeof entry === 'object' ? entry.announceChannel : undefined;
  if (value === undefined || value === null || value === '') return { channel: '', bad: false };
  if (typeof value !== 'string' || !CHANNEL_ID.test(value)) return { channel: '', bad: true, value: value };
  return { channel: value, bad: false };
}

// The sentence for a channel that is not one, said the same way wherever it is met.
function badAnnounceWhy(slug, value) {
  return 'The announceChannel of ' + slug + ' in the dev update registry is ' + JSON.stringify(value)
    + ', which is not a Slack channel id (C or G followed by capital letters and digits)';
}

function readAnnounceChannel(slug, file) {
  const got = readRegistry(file);
  if (got.state !== 'ok') return { state: got.state, file: got.file, why: got.why, channel: '' };
  const want = String(slug || '').trim().toLowerCase();
  const found = got.registry.repos.filter(function (r) {
    return r && String(r.repo || '').trim().toLowerCase() === want;
  })[0];
  if (!found) {
    return { state: 'ok', file: got.file, channel: '',
      why: slug + ' is not listed in the dev update registry at ' + got.file + ', so it has no announcements channel.' };
  }
  const judged = announceChannelOf(found);
  // `bad` keeps a channel that is not one apart from none named, for a caller that must not read a
  // config error as "does not announce" (skills/milestone/create-milestone.sh, claude-config#3669).
  if (judged.bad) return { state: 'ok', file: got.file, channel: '', bad: true, why: badAnnounceWhy(slug, judged.value) + '. The file is ' + got.file + '.' };
  if (!judged.channel) {
    return { state: 'ok', file: got.file, channel: '',
      why: 'The entry for ' + slug + ' in the dev update registry at ' + got.file + ' names no announceChannel, so '
        + 'the changelog/announce label is not in use there and the merge gate refuses it. If the entry '
        + 'used to name one, the key was lost: add "announceChannel": "<channel id>" to that entry, the id '
        + 'of the channel the announcements for agents are posted in (in Slack, the channel\'s details, at the bottom).' };
  }
  return { state: 'ok', file: got.file, why: '', channel: judged.channel };
}

function managerUpdateOf(registry) {
  const inUpdate = [];
  const leftOut = [];
  const bad = registry.repos.filter(function (entry) {
    const value = entry && typeof entry === 'object' ? entry.managerUpdate : undefined;
    if (value !== undefined && typeof value !== 'boolean') return true;
    (value === false ? leftOut : inUpdate).push(entry);
    return false;
  })[0];
  const why = bad === undefined ? '' : 'The managerUpdate of ' + (bad.name || bad.repo) + ' in the dev update registry is ' + JSON.stringify(bad.managerUpdate)
    + ', which is not true or false. false leaves the app out of the managers\' update; leaving the field off keeps it in.';
  return { why: why, inUpdate: inUpdate, leftOut: leftOut };
}

module.exports = {
  registryPath: registryPath,
  readRegistry: readRegistry,
  readChannel: readChannel,
  announceChannelOf: announceChannelOf,
  badAnnounceWhy: badAnnounceWhy,
  readAnnounceChannel: readAnnounceChannel,
  missingWhy: missingWhy,
  managerUpdateOf: managerUpdateOf,
  FILE_NAME: FILE_NAME,
  SKILL_DIR: SKILL_DIR,
};

// The command line, for the merge gate, which is bash.
//   path          prints where the registry lives on this Mac
//   state [file]  prints {state, file, why} as JSON for that file (default: the one above)
//   repos [file]  the same, plus `repos`, every entry's owner/name, for the scan that keeps work
//                 names out of the public repository (hooks/lib/work-names.py, claude-config#1568)
//   channel [file] the same, plus `channel`, the Slack channel id the skill saves its draft to, or
//                 "" with `why` saying what is missing (claude-config#2564)
//   announce-channel <owner/name> [file]
//                 the same, plus `channel`, the id of the channel that repository's announcements for
//                 agents are drafted in, or "" with `why` (claude-config#3665). It is what the merge
//                 gate's refusal of a changelog/announce label says to run, to tell a repository that
//                 never announced from one whose key was lost. `bad` is true when the entry names a
//                 channel that is not a channel id, which is no answer to "does it announce".
if (require.main === module) {
  const cmd = process.argv[2];
  if (cmd === 'path') {
    process.stdout.write(registryPath() + '\n');
  } else if (cmd === 'announce-channel' && typeof process.argv[3] === 'string' && process.argv[3].trim()) {
    const got = readAnnounceChannel(process.argv[3], process.argv[4] || registryPath());
    process.stdout.write(JSON.stringify({ state: got.state, file: got.file, why: got.why || '', channel: got.channel, bad: got.bad === true }) + '\n');
  } else if (cmd === 'channel') {
    const got = readChannel(process.argv[3] || registryPath());
    process.stdout.write(JSON.stringify({ state: got.state, file: got.file, why: got.why || '', channel: got.channel }) + '\n');
  } else if (cmd === 'state' || cmd === 'repos') {
    const got = readRegistry(process.argv[3] || registryPath());
    const out = { state: got.state, file: got.file, why: got.why || '' };
    if (cmd === 'repos') {
      out.repos = got.state === 'ok'
        ? got.registry.repos.map(function (e) { return e && typeof e.repo === 'string' ? e.repo : ''; }).filter(Boolean)
        : [];
    }
    process.stdout.write(JSON.stringify(out) + '\n');
  } else {
    process.stderr.write('Usage: dev-update-registry.js path | state [file] | repos [file] | channel [file] | announce-channel <owner/name> [file]\n');
    process.exit(2);
  }
}
