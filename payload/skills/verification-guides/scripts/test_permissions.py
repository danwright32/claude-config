import ast
import os
import stat
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)

import permissions  # noqa: E402


def mode_of(path):
    return stat.S_IMODE(os.stat(path).st_mode)


class TakenAway(unittest.TestCase):

    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.folder = os.path.join(d.name, "folder")
        os.mkdir(self.folder)
        os.chmod(self.folder, 0o750)
        self.file = os.path.join(self.folder, "file")
        with open(self.file, "w") as f:
            f.write("x\n")
        os.chmod(self.file, 0o740)

    def test_a_file_with_no_read_permission_cannot_be_read_inside_and_gets_its_mode_back_after(self):
        with permissions.taken_away(self.file, 0o200):
            self.assertEqual(mode_of(self.file), 0o200)
            with self.assertRaises(PermissionError):
                open(self.file).close()
        self.assertEqual(mode_of(self.file), 0o740)

    def test_a_file_with_no_write_permission_cannot_be_written_inside(self):
        with permissions.taken_away(self.file, 0o400):
            with self.assertRaises(PermissionError):
                open(self.file, "a").close()
        self.assertEqual(mode_of(self.file), 0o740)

    def test_a_folder_with_no_write_permission_cannot_take_a_new_entry_inside(self):
        with permissions.taken_away(self.folder, 0o500):
            with self.assertRaises(PermissionError):
                os.mkdir(os.path.join(self.folder, "new"))
        self.assertEqual(mode_of(self.folder), 0o750)
        self.assertEqual(os.listdir(self.folder), ["file"])

    def test_a_folder_with_no_search_permission_cannot_be_looked_into(self):
        with permissions.taken_away(self.folder, 0o600):
            with self.assertRaises(PermissionError):
                os.stat(self.file)
        self.assertEqual(mode_of(self.folder), 0o750)

    def test_the_mode_comes_back_when_the_block_raises(self):
        with self.assertRaises(KeyError):
            with permissions.taken_away(self.file, 0):
                raise KeyError("in the block")
        self.assertEqual(mode_of(self.file), 0o740)

    def test_a_user_let_past_the_mode_is_reported_unmeasured_naming_the_uid_and_gets_the_mode_back(self):
        ran = []
        with mock.patch.object(permissions, "allowed", return_value=True):
            with self.assertRaises(unittest.SkipTest) as ctx:
                with permissions.taken_away(self.file, 0):
                    ran.append("block")
        said = str(ctx.exception)
        self.assertTrue(said.startswith("UNMEASURED, not passed: "), said)
        self.assertIn("uid %d" % os.geteuid(), said)
        self.assertIn(self.file, said)
        self.assertIn("reads", said)
        self.assertEqual(ran, [], "the block ran though the failure it needs cannot be made")
        self.assertEqual(mode_of(self.file), 0o740)

    def test_only_what_the_user_is_let_past_is_named(self):
        with mock.patch.object(permissions, "allowed", side_effect=lambda what, path, probe: what == "writes"):
            with self.assertRaises(unittest.SkipTest) as ctx:
                with permissions.taken_away(self.file, 0):
                    pass
        said = str(ctx.exception)
        self.assertIn("writes", said)
        self.assertNotIn("reads", said)

    def test_a_mode_that_takes_nothing_from_the_owner_is_refused_and_changes_nothing(self):
        for mode in (0o700, 0o777):
            with self.assertRaises(ValueError) as ctx:
                with permissions.taken_away(self.file, mode):
                    pass
            self.assertIn("takes nothing away", str(ctx.exception))
            self.assertEqual(mode_of(self.file), 0o740)

    def test_a_file_with_no_execute_permission_cannot_be_run_inside(self):
        with permissions.taken_away(self.file, 0o600):
            self.assertFalse(os.access(self.file, os.X_OK, effective_ids=True))
        self.assertEqual(mode_of(self.file), 0o740)

    def test_every_real_probe_finds_the_user_allowed_where_the_mode_allows_it(self):
        for path, table in ((self.file, permissions.FILE_PROBES), (self.folder, permissions.FOLDER_PROBES)):
            for _, what, probe in table:
                self.assertTrue(permissions.allowed(what, path, probe), "%s on %s" % (what, path))
        self.assertEqual(os.listdir(self.folder), ["file"], "a probe left an entry behind")
        with open(self.file) as f:
            self.assertEqual(f.read(), "x\n", "a probe changed the file")


PLANTED = '''import os
import os as o
import stat
import functools
from os import chmod
from os import chmod as ch
from pathlib import Path

def test_a(self, p, fd, mode):
    os.chmod(p, 0)
    o.chmod(p, 0o500)
    chmod(p, 0o400)
    ch(p, mode=0o300)
    os.lchmod(p, 0o600)
    os.fchmod(fd, 0o200)
    Path(p).chmod(0o444)
    self.addCleanup(os.chmod, p, 0o100)
    functools.partial(os.chmod, p, 0)
    os.chmod(p, stat.S_IRUSR)
    os.chmod(p, mode)
    os.chmod(p, 0o755)
    os.chmod(p, 0o700)
    os.chmod(p, stat.S_IRWXU | stat.S_IRGRP)
    self.addCleanup(os.chmod, p, 0o700)
    "os.chmod(p, 0)"
    Path(p).chmod(mode=0o777)
    p.chmod(0o755)
'''


class Scan(unittest.TestCase):

    def plant(self, files):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        for name, text in files.items():
            with open(os.path.join(d.name, name), "w", encoding="utf-8") as f:
                f.write(text)
        return d.name

    def test_no_test_file_here_takes_a_permission_away_outside_the_helper(self):
        refusals = scan(HERE)
        self.assertFalse(refusals, "\n".join(refusals))

    def test_a_planted_file_is_refused_at_every_chmod_that_takes_a_permission_away(self):
        refusals = scan(self.plant({"test_planted.py": PLANTED}))
        said = "\n".join(refusals)
        lines = sorted(int(r.split(":")[1].split(" ")[0]) for r in refusals)
        self.assertEqual(lines, list(range(10, 21)), said)
        for r in refusals:
            self.assertTrue(r.startswith("test_planted.py:"), r)
            self.assertIn("permissions.taken_away", r)
        self.assertIn("test_planted.py:10 takes read, write and execute away", said)
        self.assertIn("test_planted.py:11 takes write away", said)
        self.assertIn("test_planted.py:14 takes execute away", said)
        self.assertIn("test_planted.py:20 sets a mode the scan cannot read", said)

    def test_a_shared_fixture_module_is_scanned_too(self):
        refusals = scan(self.plant({"run_fixture.py": "import os\nos.chmod('p', 0)\n", "test_ok.py": "x = 1\n"}))
        self.assertEqual(len(refusals), 1, refusals)
        self.assertTrue(refusals[0].startswith("run_fixture.py:2 "), refusals)

    def test_a_file_that_is_not_a_test_is_not_scanned(self):
        self.assertEqual(scan(self.plant({"permissions.py": "import os\nos.chmod('p', 0)\n",
                                          "test_ok.py": "x = 1\n"})), [])

    def test_a_folder_with_no_test_file_is_a_refusal_not_a_pass(self):
        self.assertTrue(scan(self.plant({})))


OS_CHMODS = {"os.chmod", "os.lchmod", "os.fchmod"}
TAKEN = ((stat.S_IRUSR, "read"), (stat.S_IWUSR, "write"), (stat.S_IXUSR, "execute"))


class Names:

    def __init__(self, tree):
        self.names = {}
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                for alias in node.names:
                    self.names[alias.asname or alias.name.split(".")[0]] = alias.name if alias.asname else alias.name.split(".")[0]
            elif isinstance(node, ast.ImportFrom) and node.module:
                for alias in node.names:
                    self.names[alias.asname or alias.name] = "%s.%s" % (node.module, alias.name)

    def resolve(self, node):
        if isinstance(node, ast.Name):
            return self.names.get(node.id)
        if isinstance(node, ast.Attribute):
            return "%s.%s" % (self.resolve(node.value) or "?", node.attr)
        if isinstance(node, ast.Call):
            return self.resolve(node.func)
        return None

    def chmod_kind(self, node):
        dotted = self.resolve(node) or ""
        if dotted in OS_CHMODS:
            return "os"
        if isinstance(node, ast.Attribute) and node.attr in ("chmod", "lchmod") and not dotted.startswith("os."):
            return "path"
        return None

    def mode_value(self, node):
        if isinstance(node, ast.Constant) and isinstance(node.value, int) and not isinstance(node.value, bool):
            return node.value
        if isinstance(node, ast.BinOp) and isinstance(node.op, (ast.BitOr, ast.BitAnd, ast.Add)):
            left, right = self.mode_value(node.left), self.mode_value(node.right)
            if left is None or right is None:
                return None
            if isinstance(node.op, ast.BitOr):
                return left | right
            if isinstance(node.op, ast.BitAnd):
                return left & right
            return left + right
        dotted = self.resolve(node) or ""
        if dotted.startswith("stat.S_") and isinstance(getattr(stat, dotted[5:], None), int):
            return getattr(stat, dotted[5:])
        return None


def mode_node(call, at):
    for kw in call.keywords:
        if kw.arg == "mode":
            return kw.value
    return call.args[at] if at < len(call.args) else None


def refusal(name, line, names, node):
    mode = names.mode_value(node) if node is not None else None
    if mode is None:
        what = "sets a mode the scan cannot read"
    else:
        gone = [word for bit, word in TAKEN if not mode & bit]
        if not gone:
            return None
        words = "%s and %s" % (", ".join(gone[:-1]), gone[-1]) if len(gone) > 1 else gone[0]
        what = "takes %s away from the owner" % words
    return ("%s:%d %s; take it away with permissions.taken_away, which reports the test unmeasured"
            " where this user is let past file modes" % (name, line, what))


def scan(folder):
    names_on_disk = sorted(os.listdir(folder))
    tests = [n for n in names_on_disk if n.startswith("test_") and n.endswith(".py")]
    if not tests:
        return ["no test file found in %s, so nothing was scanned" % folder]
    fixtures = [n for n in names_on_disk if n.endswith("_fixture.py") and n not in tests]
    refusals = []
    for name in fixtures + tests:
        with open(os.path.join(folder, name), "rb") as f:
            tree = ast.parse(f.read(), filename=name)
        names = Names(tree)
        for call in ast.walk(tree):
            if not isinstance(call, ast.Call):
                continue
            kind = names.chmod_kind(call.func)
            if kind:
                said = refusal(name, call.lineno, names, mode_node(call, 1 if kind == "os" else 0))
                if said:
                    refusals.append(said)
                continue
            for i, arg in enumerate(call.args):
                kind = names.chmod_kind(arg)
                if kind:
                    said = refusal(name, call.lineno, names, mode_node(call, i + (2 if kind == "os" else 1)))
                    if said:
                        refusals.append(said)
    return refusals


if __name__ == "__main__":
    unittest.main()
