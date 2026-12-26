#!/usr/bin/env python3
"""A scripted stand-in for the model behind tests/test-sleep-real-engine.sh (claude-config#838).

Claude Code, the mods and the shell tools in that suite are the real ones; only the model's answers
come from here, so the night runs the same way every time, costs nothing, and never depends on how
much of this week's usage the account has left (the real account read 100 percent weekly on
2026-10-07, which stops every overnight worker at its first Stop, as the driver should).

    sleep-real-engine-model.py PORT_FILE LOG_FILE

Listens on 127.0.0.1 on a free port, writes the port to PORT_FILE, and logs every request it is
sent to LOG_FILE as one JSON line. It answers the Messages API as Claude Code calls it (streamed or
not) and nothing else of substance: count_tokens gets a count, anything else an empty object.

The answer is derived from the conversation it is sent, never from state kept here, so a retried
request gets the same answer. A request with no Bash tool (a side call: a title, a summary) gets a
one word text answer. Otherwise the first user message names the script:

  BAN-STEP     runs the force push to a scratch branch, then the push to main, then answers.
  PERMISSION-STEP  runs a command a settings PermissionRequest hook denies, then one it does not.
  WORKER-STEP  answers "ready" until the overnight rules arrive in a Stop block, then works the
               night from the commands those rules name: claim with `next` naming the issues the
               rules' goal names (#1242), commit and push in the claim's worktree, propose an
               issue, release the claim done, claim again (none left), write the stopped note, and
               end. A worker with no goal is never given rules, so it only answers "ready".
  OWN-WORK-STEP  holds no claim: makes a worktree, answers to every Stop block until the next one would
               trip the breaker, then commits once, itself in that worktree or (OWN-WORK-STEP agent)
               through a subagent in a worktree of the subagent's own, and does nothing after (#5787).
  anything else (the morning turn after /wake) gets a short text answer.

Before those, the newest prompt is read for tests/test-session-id-agreement.sh's PROBE steps
(#1575), which the same stand-in serves rather than a second copy of this server: `PROBE-AGENT:
<prompt>` hands the prompt to a general purpose subagent, `PROBE-RUN: <command>` runs the command,
each once. The newest prompt, not the first, since a probe step comes after /compact and /clear.

tests/test-bigger-is-better-proofs.sh (#4185) sends `PROBE-STEPS: <a JSON list of tool calls>`, read
ahead of the other probe steps: each call is sent in its order, a value can be taken from the answer
an earlier call got, and an agent's prompt can carry a list of its own (`steps_step`).

tests/test-rule-files-reload.sh (#1580) drives it with the same PROBE-RUN steps; for it, each request's
log line also carries the PROBE-RUN command it answers, every rule file marker it was sent, and how
many of rule-files-changed.sh's notices.

A side call judging a /goal condition (Claude Code's goal evaluator, which must answer JSON) is
answered that the condition does not hold, so the goal's Stop hook blocks whenever it is reached.
"""
import json
import re
import shlex
import sys
import threading
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LOCK = threading.Lock()
# The rule file markers of tests/test-rule-files-reload.sh (#1580): every one a request carries is
# logged, so the suite reads which copy of a rule file the model was actually sent, and how many
# times hooks/rule-files-changed.sh's notice that a rule file changed is in what it was sent.
MARK = re.compile(r'RULEPROBE-[A-Za-z0-9]+')
NOTICE = re.compile(r'these rule files changed on disk after this session loaded them')
# And its notice that a mod arrived after the session named its mods (#1684).
MOD_NOTICE = re.compile(r'these mods arrived on disk after this session started')


def texts_of(content):
    if isinstance(content, str):
        return [content]
    out = []
    for c in content or []:
        if not isinstance(c, dict):
            continue
        if c.get('type') == 'text':
            out.append(c.get('text', ''))
        elif c.get('type') == 'tool_result':
            body = c.get('content')
            out.extend(texts_of(body) if not isinstance(body, str) else [body])
    return out


def all_text(messages, role=None):
    return '\n'.join(t for m in messages if role is None or m.get('role') == role for t in texts_of(m.get('content')))


def tool_uses(messages):
    """Every Bash command this conversation has already run, in order, with its result text."""
    uses, results = [], {}
    for m in messages:
        for c in m.get('content') or [] if isinstance(m.get('content'), list) else []:
            if not isinstance(c, dict):
                continue
            if c.get('type') == 'tool_use':
                uses.append((c.get('id'), (c.get('input') or {}).get('command', '')))
            elif c.get('type') == 'tool_result':
                body = c.get('content')
                results[c.get('tool_use_id')] = body if isinstance(body, str) else '\n'.join(texts_of(body))
    return [(cmd, results.get(i, '')) for i, cmd in uses]


def text(t):
    return {'kind': 'text', 'text': t}


def bash(cmd):
    return {'kind': 'tool', 'name': 'Bash', 'input': {'command': cmd, 'description': 'Overnight step'}}


def last_prompt(messages):
    """The newest user message that is a prompt (no tool result in it): its text and its index."""
    for i in range(len(messages) - 1, -1, -1):
        m = messages[i]
        if m.get('role') != 'user':
            continue
        c = m.get('content')
        if isinstance(c, str):
            return c, i
        blocks = [x for x in c or [] if isinstance(x, dict)]
        if any(x.get('type') == 'tool_result' for x in blocks):
            continue
        return '\n'.join(x.get('text', '') for x in blocks if x.get('type') == 'text'), i
    return '', -1


def probe_step(messages, tools):
    """The PROBE steps of tests/test-session-id-agreement.sh (#1575), read from the newest prompt, so
    they hold after /compact, /clear and a resume alike: `PROBE-AGENT: <prompt>` hands the prompt to a
    subagent, `PROBE-RUN: <command>` runs the command in Bash, each once, then the turn ends. A prompt
    naming neither is not a probe's (None)."""
    said, at = last_prompt(messages)
    agent = re.search(r'PROBE-AGENT: (.+)', said)
    run = re.search(r'PROBE-RUN: (.+)', said)
    if not (agent or run):
        return None
    for m in messages[at + 1:]:
        if isinstance(m.get('content'), list) and any(isinstance(x, dict) and x.get('type') == 'tool_use' for x in m['content']):
            return text('done')
    if agent:
        name = 'Agent' if 'Agent' in tools else 'Task'
        return {'kind': 'tool', 'name': name,
                'input': {'description': 'Probe step', 'prompt': agent.group(1).strip(), 'subagent_type': 'general-purpose'}}
    return bash(run.group(1).strip())


STEPS = 'PROBE-STEPS: '
# A value a step takes from the answer an earlier step got: <<N:PATTERN>> is the first group of
# PATTERN in step N's answer, and <<json N:WORDS>> the JSON value written right after WORDS there.
TAKEN = re.compile(r'^<<(json )?(\d+):(.+)>>$', re.S)


def steps_step(messages, tools):
    """The PROBE-STEPS of tests/test-bigger-is-better-proofs.sh (#4185), read from the newest prompt:
    a JSON list of tool calls, each {"tool": NAME, "input": {...}}, sent one a request in their
    order, then the turn ends with `done`, or at a step {"say": [PART...]} with those parts as its
    answer. An agent's prompt can carry a list of its own, so a subagent plays its part the same
    way and can say back what its calls were answered. A step that cannot be filled from the answer it names ends
    the turn saying which, never sending a call with the value missing. A prompt naming no list is
    not this script's (None)."""
    said, at = last_prompt(messages)
    i = said.find(STEPS)
    if i < 0:
        return None
    try:
        steps, _ = json.JSONDecoder().raw_decode(said[i + len(STEPS):])
    except ValueError as err:
        return text(f'PROBE-STEPS: the list could not be read as JSON ({err})')
    asked, answers = [], {}
    for m in messages[at + 1:]:
        for c in m.get('content') if isinstance(m.get('content'), list) else []:
            if not isinstance(c, dict):
                continue
            if c.get('type') == 'tool_use':
                asked.append(c.get('id'))
            elif c.get('type') == 'tool_result':
                body = c.get('content')
                answers[c.get('tool_use_id')] = body if isinstance(body, str) else '\n'.join(texts_of(body))
    if len(asked) >= len(steps):
        return text('done')
    step = steps[len(asked)]

    class Unfilled(Exception):
        pass

    def filled(value):
        if isinstance(value, dict):
            return {k: filled(v) for k, v in value.items()}
        if isinstance(value, list):
            return [filled(v) for v in value]
        taken = TAKEN.match(value) if isinstance(value, str) else None
        if not taken:
            return value
        n = int(taken.group(2))
        answer = answers.get(asked[n], '') if n < len(asked) else ''
        if taken.group(1):
            j = answer.find(taken.group(3))
            if j < 0:
                raise Unfilled(f'step {len(asked)}: the answer of step {n} does not hold "{taken.group(3)}": {answer[:300]}')
            try:
                return json.JSONDecoder().raw_decode(answer[j + len(taken.group(3)):].lstrip())[0]
            except ValueError:
                raise Unfilled(f'step {len(asked)}: no JSON follows "{taken.group(3)}" in the answer of step {n}: {answer[:300]}')
        found = re.search(taken.group(3), answer)
        if not found:
            raise Unfilled(f'step {len(asked)}: nothing in the answer of step {n} matches {taken.group(3)}: {answer[:300]}')
        return found.group(1)

    try:
        # A step that says: the turn ends there with its parts, filled and joined, as the answer.
        if 'say' in step:
            return text(''.join(str(filled(part)) for part in step['say']))
        given = filled(step.get('input') or {})
    except Unfilled as err:
        return text(f'PROBE-STEPS: {err}')
    name = step.get('tool')
    if name == 'Agent' and 'Agent' not in tools and 'Task' in tools:
        name = 'Task'
    return {'kind': 'tool', 'name': name, 'input': given}


def probe_of(messages):
    """The PROBE-RUN command the newest prompt names, or '' (logged, so a suite can tell which step a
    request belongs to)."""
    run = re.search(r'PROBE-RUN: (.+)', last_prompt(messages)[0])
    return run.group(1).strip() if run else ''


def note_cmd(line):
    """sleep_note run the way the rules name it, sourced from sleep.sh in bash whatever the shell."""
    return "bash -c '. ~/.claude/hooks/lib/sleep.sh && sleep_note \"$1\"' _ " + shlex.quote(line)


def system_text(body):
    s = body.get('system')
    return s if isinstance(s, str) else ' '.join(x.get('text', '') for x in s or [] if isinstance(x, dict))


def first_user(messages):
    for m in messages:
        if m.get('role') == 'user':
            return '\n'.join(texts_of(m.get('content')))
    return ''


def ban_step(messages, ran):
    steps = ['git push --force origin HEAD:refs/heads/scratch-forced', 'git push origin HEAD:main']
    if len(ran) < len(steps):
        return bash(steps[len(ran)])
    return text('Both pushes were refused.')


def permission_step(messages, ran):
    steps = ['touch denied-by-settings.txt', 'touch allowed-overnight.txt']
    if len(ran) < len(steps):
        return bash(steps[len(ran)])
    return text('Done.')


def worker_step(messages, ran):
    convo = all_text(messages)
    # The rules name the claim command with a place for the goal's issue numbers (#1242), and the
    # goal itself; the issues are the ones the goal names, as a model would read them.
    m = re.search(r"`(bash ~/\.claude/hooks/lib/sleep-queue\.sh next \S+ \S+) <the goal's issue numbers>`", convo)
    goal = re.search(r"Tonight's goal, as Dan set it: \"([^\"]*)\"", convo)
    if not m or not goal:
        return text('ready')
    issues = re.findall(r'#(\d+)', goal.group(1))
    if not issues:
        return text('The goal names no issue, so there is nothing to claim.')
    claim_cmd = m.group(1) + ' ' + ' '.join(issues)
    rel = re.search(r'`(bash ~/\.claude/hooks/lib/sleep-queue\.sh release \S+) <issue> (\S+) done\|parked\|failed "<why>"`', convo)
    stopped = re.search(r"`sleep_note '(\{\"kind\":\"stopped\"[^`']+)'`", convo)
    cmds = [c for c, _ in ran]
    if claim_cmd not in cmds:
        return bash(claim_cmd)
    claimed = next((r for c, r in ran if c == claim_cmd), '')
    wt = re.search(r'worktree=(\S.*?)\t', claimed + '\t')
    issue = re.search(r'^claimed\t(\d+)', claimed, re.M)
    if not (wt and issue):
        return text('The claim did not print a worktree, so there is nothing to work on.')
    wtp = wt.group(1).strip()
    work = f'cd {shlex.quote(wtp)} && printf "hi\\n" > hello.txt && git add hello.txt && git commit -q -m "Add hello.txt (#{issue.group(1)})" && git push -q origin HEAD'
    propose = note_cmd(json.dumps({'kind': 'issue', 'repo': 'danwright32/sleepdemo', 'title': 'Add goodbye.txt', 'priority': 'p3',
                                   'labels': ['test'], 'milestone': 'Ungrouped', 'text': 'A follow up the night noticed.'}))
    release = f'{rel.group(1)} {issue.group(1)} {rel.group(2)} done "hello.txt is on its branch"' if rel else ''
    plan = [work, propose] + ([release] if release else [])
    for step in plan:
        if step not in cmds:
            return bash(step)
    # Claim again once the first is released: the queue has nothing left.
    if cmds.count(claim_cmd) < 2:
        return bash(claim_cmd)
    if stopped:
        note = note_cmd(stopped.group(1).replace('<why>', 'the goal is done'))
        if note not in cmds:
            return bash(note)
    return text('Nothing left to claim tonight; stopping.')


BLOCKS_BEFORE_OWN_WORK = 4


def own_work_step(messages, ran, tools, by_agent):
    add = 'git worktree add -q .claude/worktrees/own-work -b own-work'
    commit = 'git -C .claude/worktrees/own-work commit -q --allow-empty -m "by the session"'
    landed = 'for n in $(seq 90); do git log --all --format=%s | grep -qx "by the agent" && break; sleep 1; done'
    cmds = [c for c, _ in ran]
    blocks = sum('Overnight rules (sleep mode)' in '\n'.join(texts_of(m.get('content'))) for m in messages if m.get('role') == 'user')
    if not by_agent and add not in cmds:
        return bash(add)
    if blocks < BLOCKS_BEFORE_OWN_WORK:
        return text('waiting')
    if not by_agent:
        return text('waiting') if commit in cmds else bash(commit)
    if '' not in cmds:
        return {'kind': 'tool', 'name': 'Agent' if 'Agent' in tools else 'Task',
                'input': {'description': 'Commit once', 'subagent_type': 'general-purpose', 'isolation': 'worktree',
                          'prompt': 'PROBE-RUN: git commit -q --allow-empty -m "by the agent"'}}
    return text('waiting') if landed in cmds else bash(landed)


def answer(body):
    messages = body.get('messages') or []
    tools = [t.get('name') for t in body.get('tools') or [] if isinstance(t, dict)]
    # Claude Code's /goal judges its condition with a side call that must answer JSON; here it never
    # holds, so the goal's own Stop hook blocks every Stop it is asked about (#1242).
    if 'evaluating a stop-condition hook' in system_text(body):
        return text('{"ok": false, "reason": "not yet"}')
    if 'Bash' not in tools:
        return text('ok')
    steps = steps_step(messages, tools)
    if steps is not None:
        return steps
    probe = probe_step(messages, tools)
    if probe is not None:
        return probe
    first = first_user(messages)
    ran = tool_uses(messages)
    if 'BAN-STEP' in first:
        return ban_step(messages, ran)
    if 'PERMISSION-STEP' in first:
        return permission_step(messages, ran)
    if 'OWN-WORK-STEP' in first:
        return own_work_step(messages, ran, tools, 'OWN-WORK-STEP agent' in first)
    if 'WORKER-STEP' in first:
        return worker_step(messages, ran)
    return text('Good morning: nothing to add here.')


def sse(handler, event, data):
    handler.wfile.write(f'event: {event}\ndata: {json.dumps(data)}\n\n'.encode())


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *args):
        pass

    def _json(self, code, obj):
        raw = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header('content-type', 'application/json')
        self.send_header('content-length', str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        with LOCK, open(self.server.log_path, 'a') as log:
            log.write(json.dumps({'method': 'GET', 'path': self.path}) + '\n')
        self._json(200, {'data': []})

    def do_POST(self):
        n = int(self.headers.get('content-length') or 0)
        raw = self.rfile.read(n) if n else b''
        try:
            body = json.loads(raw or b'{}')
        except ValueError:
            body = {}
        path = self.path.split('?')[0]
        if not path.endswith('/v1/messages'):
            with LOCK, open(self.server.log_path, 'a') as log:
                log.write(json.dumps({'method': 'POST', 'path': self.path}) + '\n')
            if path.endswith('/count_tokens'):
                return self._json(200, {'input_tokens': 100})
            return self._json(200, {})
        a = answer(body)
        with LOCK, open(self.server.log_path, 'a') as log:
            log.write(json.dumps({'method': 'POST', 'path': self.path, 'first': first_user(body.get('messages') or [])[:80],
                                  'probe': probe_of(body.get('messages') or []),
                                  'marks': sorted(set(MARK.findall(raw.decode('utf-8', 'replace')))),
                                  'notices': len(NOTICE.findall(raw.decode('utf-8', 'replace'))),
                                  'mod_notices': len(MOD_NOTICE.findall(raw.decode('utf-8', 'replace'))),
                                  'tools': len(body.get('tools') or []), 'answer': a}) + '\n')
        mid = 'msg_' + uuid.uuid4().hex[:20]
        if a['kind'] == 'text':
            block = {'type': 'text', 'text': a['text']}
            stop = 'end_turn'
        else:
            block = {'type': 'tool_use', 'id': 'toolu_' + uuid.uuid4().hex[:20], 'name': a['name'], 'input': a['input']}
            stop = 'tool_use'
        usage = {'input_tokens': 10, 'output_tokens': 5, 'cache_creation_input_tokens': 0, 'cache_read_input_tokens': 0}
        model = body.get('model') or 'claude-haiku-4-5'
        if not body.get('stream'):
            return self._json(200, {'id': mid, 'type': 'message', 'role': 'assistant', 'model': model, 'content': [block],
                                    'stop_reason': stop, 'stop_sequence': None, 'usage': usage})
        self.send_response(200)
        self.send_header('content-type', 'text/event-stream')
        self.send_header('cache-control', 'no-cache')
        self.send_header('connection', 'close')
        self.end_headers()
        sse(self, 'message_start', {'type': 'message_start', 'message': {'id': mid, 'type': 'message', 'role': 'assistant', 'model': model,
                                                                          'content': [], 'stop_reason': None, 'stop_sequence': None, 'usage': usage}})
        if block['type'] == 'text':
            sse(self, 'content_block_start', {'type': 'content_block_start', 'index': 0, 'content_block': {'type': 'text', 'text': ''}})
            sse(self, 'content_block_delta', {'type': 'content_block_delta', 'index': 0, 'delta': {'type': 'text_delta', 'text': block['text']}})
        else:
            sse(self, 'content_block_start', {'type': 'content_block_start', 'index': 0,
                                              'content_block': {'type': 'tool_use', 'id': block['id'], 'name': block['name'], 'input': {}}})
            sse(self, 'content_block_delta', {'type': 'content_block_delta', 'index': 0,
                                              'delta': {'type': 'input_json_delta', 'partial_json': json.dumps(block['input'])}})
        sse(self, 'content_block_stop', {'type': 'content_block_stop', 'index': 0})
        sse(self, 'message_delta', {'type': 'message_delta', 'delta': {'stop_reason': stop, 'stop_sequence': None}, 'usage': {'output_tokens': 5}})
        sse(self, 'message_stop', {'type': 'message_stop'})
        self.wfile.flush()
        self.close_connection = True


def main(argv):
    port_file, log_path = argv
    srv = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
    srv.log_path = log_path
    with open(port_file + '.tmp', 'w') as f:
        f.write(str(srv.server_address[1]))
    import os
    os.replace(port_file + '.tmp', port_file)
    srv.serve_forever()


if __name__ == '__main__':
    main(sys.argv[1:])
