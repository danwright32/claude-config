'use strict';

const path = require('path');
const { spawnSync } = require('child_process');

const ALLOWANCE_PATH = path.join(__dirname, 'gh-allowance.sh');
const ALLOWANCE_STOP_EXIT = 75;
const ALLOWANCE_MARK = 'STOPPED FOR THE GITHUB ALLOWANCE:';
const ALLOWANCE_RUN = process.env.GHA_RUN || 'gh-account' + process.pid + '.' + Math.random().toString(36).slice(2, 10);
const GH_TIMEOUT_MS = 120000;
const GH_HOST = 'github.com';
const LOGIN = /^[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}$/;
const SLUG = /^[\w.-]+\/[\w.-]+$/;
const SIGN_IN = 'gh auth login --hostname ' + GH_HOST + ' --git-protocol https --web';

class Refusal extends Error {}
class Unreachable extends Error {}

function ghBin() { return process.env.PENNIE_DEV_UPDATE_GH || 'gh'; }

function envWithToken(token) {
  const env = Object.assign({}, process.env);
  delete env.GH_TOKEN;
  delete env.GITHUB_TOKEN;
  if (token) env.GH_TOKEN = token;
  return env;
}

const ACCOUNTS = new Map();
function readAs(account, who) {
  if (!ACCOUNTS.has(account)) {
    const r = spawnSync(ghBin(), ['auth', 'token', '--hostname', GH_HOST, '-u', account],
      { encoding: 'utf8', timeout: GH_TIMEOUT_MS, env: envWithToken(null) });
    if (r.error) throw new Unreachable('gh could not run to find the token of ' + account + ': ' + r.error.message);
    const token = r.status === 0 ? String(r.stdout || '').trim() : '';
    ACCOUNTS.set(account, token ? { account: account, token: token } : {
      refusal: 'is read as the GitHub account ' + account + ', which is not signed in to gh on this Mac (gh found no token for it: '
        + (String(r.stderr || '').trim() || 'exit ' + r.status) + '), so it was not read as any other account either. Sign it in with: '
        + SIGN_IN + ' and choose ' + account + ' in the browser. gh makes a newly signed in account the active one, so switch back '
        + 'afterwards if another session relies on the account active now.',
    });
  }
  const got = ACCOUNTS.get(account);
  if (got.refusal) throw new Refusal(who + ' ' + got.refusal);
  return got;
}

function ghCall(as, words, options) {
  if (!as || !as.token) throw new Error('gh ' + words.join(' ') + ' was asked for without naming the account to run it as.');
  const env = Object.assign(envWithToken(as.token), { GHA_RUN: ALLOWANCE_RUN, GH_ALLOWANCE_GH: ghBin() });
  return spawnSync('bash', [ALLOWANCE_PATH, 'call'].concat(words), Object.assign({ timeout: GH_TIMEOUT_MS, env: env }, options));
}

function gh(as, apiPath, fields) {
  const r = ghCall(as, ['api', apiPath].concat(fields || []), { encoding: 'utf8', maxBuffer: 256 * 1024 * 1024 });
  if (r.error) throw new Unreachable('gh could not run for ' + apiPath + ' (read as ' + as.account + '): ' + r.error.message);
  const lines = String(r.stderr || '').split('\n');
  lines.forEach(function (l) { if (l.indexOf('gh-allowance:') === 0) process.stderr.write(l + '\n'); });
  const stopped = r.status === ALLOWANCE_STOP_EXIT && lines.filter(function (l) { return l.indexOf(ALLOWANCE_MARK) === 0; })[0];
  if (stopped) throw new Unreachable('gh api ' + apiPath + ', read as ' + as.account + ', was not read: ' + stopped.trim());
  if (r.status !== 0) {
    const said = String(r.stderr || r.stdout || '').trim();
    throw new Unreachable('gh api ' + apiPath + ', read as ' + as.account + ', failed (exit ' + r.status + '): ' + said
      + (/HTTP 404|Not Found/.test(said) ? '. GitHub also answers 404 when ' + as.account + ' cannot see a private repo, so check that it '
        + 'still has access, and that the registry names the account that does' : ''));
  }
  try { return JSON.parse(r.stdout); }
  catch (e) { throw new Unreachable('gh api ' + apiPath + ' returned something that is not JSON: ' + String(r.stdout).slice(0, 200)); }
}

module.exports = {
  Refusal: Refusal,
  Unreachable: Unreachable,
  LOGIN: LOGIN,
  SLUG: SLUG,
  readAs: readAs,
  ghCall: ghCall,
  gh: gh,
};
