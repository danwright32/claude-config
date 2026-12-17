"""Tests for the two merge_check.py commands the merge gate hook sends its file mode read with
(claude-config#5317): modes-calls prints gh's words for each read the verdict asks for, built by the
judge's own _modes_calls, and modes-join prints their answers as one, joined by the judge's own
_modes_joined. The hook's suite, hooks/test-require-verification-run.sh, runs both through the hook.
"""

import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, HERE)

import merge_check as mc  # noqa: E402
import test_merge_check as tm  # noqa: E402

COMMITS = (tm.MB_THEN, tm.OLD, tm.MB_NOW, tm.HEAD)


def cli(*args, home=None):
    env = dict(os.environ, VERIFICATION_HOME=home) if home else None
    return subprocess.run([sys.executable, os.path.join(HERE, "merge_check.py")] + list(args),
                          capture_output=True, text=True, env=env, timeout=60)


class ModesCalls(tm.OlderRecord, unittest.TestCase):
    """A record made before main was merged into the branch, whose file's mode the verdict asks for."""

    def asking(self, path=tm.PATH):
        self.merged(tm.rows(), tm.edit(tm.rows(), *tm.OWN), tm.edit(tm.rows(), *tm.MAINS),
                    tm.edit(tm.rows(), *tm.OWN, *tm.MAINS), path=path)
        table, self.f.modes = self.f.modes, None
        self.f.save()
        return table

    def calls(self):
        r = cli("modes-calls", self.f.dir, home=self.f.home)
        self.assertEqual(r.returncode, 0, r.stderr)
        return [json.loads(line) for line in r.stdout.splitlines()]

    def test_it_prints_the_judges_own_calls_for_the_pairs_the_verdict_asks_about(self):
        self.asking()
        r = cli("verdict", self.f.dir, home=self.f.home)
        asked = json.loads(r.stdout)["need"]["modes"]["variables"]
        self.assertEqual(sorted(val for k, val in asked.items() if k.startswith("c")), sorted(COMMITS))
        self.assertEqual([val for k, val in asked.items() if k.startswith("p")], [tm.PATH])
        self.assertEqual(self.calls(), mc._modes_calls(tm.SLUG, {(c, tm.PATH) for c in COMMITS}))

    def test_a_read_too_long_for_one_command_line_is_split_and_every_pair_asked_once(self):
        path = "src/invoices/" + "a" * (mc.MODES_ARGS_MAX + 1000) + ".ts"
        self.asking(path)
        calls = self.calls()
        self.assertEqual(calls, mc._modes_calls(tm.SLUG, {(c, path) for c in COMMITS}))
        self.assertEqual(len(calls), 4)
        asked = sorted(next(w[len("c0="):] for w in call if w.startswith("c0=")) for call in calls)
        self.assertEqual(asked, sorted(COMMITS))

    def test_it_prints_nothing_when_the_verdict_asks_for_no_modes(self):
        self.f.save()
        self.assertEqual(self.calls(), [])

    def test_usage(self):
        self.assertEqual(cli("modes-calls").returncode, 2)


class ModesJoin(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()

    def tearDown(self):
        self.tmp.cleanup()

    def answers(self, *tables):
        paths = []
        for i, table in enumerate(tables):
            paths.append(os.path.join(self.tmp.name, "modes.%d.json" % i))
            tm.write(paths[-1], json.dumps(tm.modes_answer(table)))
        return paths

    def joined(self, paths):
        r = cli("modes-join", *paths)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout

    def test_several_answers_are_joined_as_the_judge_joins_them(self):
        table = {(c, tm.PATH): tm.PLAIN for c in COMMITS}
        table[(tm.HEAD, tm.PATH)] = tm.EXEC
        halves = [{k: table[k] for k in list(table)[:2]}, {k: table[k] for k in list(table)[2:]}]
        paths = self.answers(*halves)
        texts = [open(p, encoding="utf-8").read() for p in paths]
        out = self.joined(paths)
        self.assertEqual(out, mc._modes_joined(texts))
        self.assertEqual(mc._modes_read(json.loads(out)), {(c.lower(), p): m for (c, p), m in table.items()})

    def test_one_answer_is_kept_as_github_gave_it(self):
        paths = self.answers({(tm.HEAD, tm.PATH): tm.PLAIN})
        self.assertEqual(self.joined(paths), open(paths[0], encoding="utf-8").read())

    def test_an_answer_that_is_not_utf8_is_refused_by_name(self):
        path = os.path.join(self.tmp.name, "modes.0.json")
        with open(path, "wb") as f:
            f.write(b'{"data": "\xff"}')
        r = cli("modes-join", path)
        self.assertEqual(r.returncode, 4)
        self.assertIn("not UTF-8", r.stderr)
        self.assertEqual(r.stdout, "")

    def test_usage(self):
        self.assertEqual(cli("modes-join").returncode, 2)


if __name__ == "__main__":
    unittest.main()
