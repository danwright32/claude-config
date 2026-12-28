"""Refuses a test in this folder that watches a file call only through the plain open call.

The scripts here read and write their files through os.open, mostly with os.fdopen around it, so a
test that patches only builtins.open (or io.open) to see a write or a read is blind to almost every
one of them, and passes whatever the code does (claude-config#5361). A test that patches the plain
open call must patch os.open in the same test too, or say on the patching line why the plain call
is the one the code uses, with a comment of the form `# file-watch-ok: <reason>`.
"""

import ast
import os
import re
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)

ALLOWED = re.compile(r"#\s*file-watch-ok:\s*\S")
PLAIN_MODULES = ("builtins", "io")


def _dotted(node):
    """`a.b.c` for a Name or Attribute chain, else None."""
    parts = []
    while isinstance(node, ast.Attribute):
        parts.append(node.attr)
        node = node.value
    if isinstance(node, ast.Name):
        parts.append(node.id)
        return ".".join(reversed(parts))
    return None


def patched_open(call):
    """'plain' when `call` patches builtins.open or io.open, 'os' when it patches os.open, else None.
    Read: mock.patch("x.open"), mock.patch.object(x, "open"), setattr(x, "open", ...) and
    monkeypatch.setattr in either shape."""
    name = _dotted(call.func) or ""
    last = name.rsplit(".", 1)[-1]
    args = call.args
    target = None
    if last == "patch" and args and isinstance(args[0], ast.Constant) and isinstance(args[0].value, str):
        target = args[0].value
    elif last in ("object", "setattr") and len(args) >= 2 and isinstance(args[1], ast.Constant):
        owner = _dotted(args[0])
        if owner is not None and args[1].value == "open":
            target = owner + ".open"
    elif last == "setattr" and args and isinstance(args[0], ast.Constant) and isinstance(args[0].value, str):
        target = args[0].value
    if not target or not target.endswith(".open"):
        return None
    module = target[:-len(".open")].rsplit(".", 1)[-1]
    if module in PLAIN_MODULES:
        return "plain"
    if module == "os":
        return "os"
    return None


def blind_watches(source, filename="<test>"):
    """Each patch of the plain open call in `source` whose test patches no os.open and whose line
    carries no allow comment, as (line, function name). Each test method, or function at the top
    of the module, is judged with every function nested in it. Also returns how many patches of
    either kind were seen, so a reader that sees none can be told from a folder with none."""
    tree = ast.parse(source, filename)
    lines = source.splitlines()
    units = []
    for node in tree.body:
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            units.append(node)
        elif isinstance(node, ast.ClassDef):
            units.extend(n for n in node.body if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef)))
    found, seen = [], 0
    for unit in units:
        plain, through_os = [], False
        for call in (n for n in ast.walk(unit) if isinstance(n, ast.Call)):
            kind = patched_open(call)
            if kind:
                seen += 1
            if kind == "os":
                through_os = True
            elif kind == "plain":
                said = lines[call.lineno - 1:(call.end_lineno or call.lineno)]
                if not any(ALLOWED.search(line) for line in said):
                    plain.append(call.lineno)
        if not through_os:
            found.extend((line, unit.name) for line in plain)
    return found, seen


class TheCheckItself(unittest.TestCase):
    """Each shape the check must refuse or let pass, so a check that refuses nothing fails here."""

    def test_a_test_that_patches_only_builtins_open_is_refused(self):
        src = ('def test_x():\n'
               '    with mock.patch("builtins.open", side_effect=watched):\n'
               '        run()\n')
        self.assertEqual(blind_watches(src)[0], [(2, "test_x")])

    def test_each_other_spelling_of_the_plain_open_call_is_refused_too(self):
        for line in ('mock.patch("io.open", side_effect=w)', 'mock.patch.object(builtins, "open", w)',
                     'mock.patch.object(io, "open", side_effect=w)', 'monkeypatch.setattr(builtins, "open", w)',
                     'monkeypatch.setattr("builtins.open", w)', 'patch("builtins.open", w)'):
            src = "class T:\n    def test_x(self):\n        with %s:\n            run()\n" % line
            self.assertEqual(blind_watches(src)[0], [(3, "test_x")], line)

    def test_one_that_patches_os_open_beside_it_passes(self):
        src = ('class T:\n'
               '    def test_x(self):\n'
               '        with mock.patch("builtins.open", side_effect=w), mock.patch.object(egress.os, "open", side_effect=o):\n'
               '            run()\n')
        self.assertEqual(blind_watches(src), ([], 2))

    def test_os_open_patched_in_another_test_does_not_excuse_this_one(self):
        src = ('class T:\n'
               '    def test_a(self):\n'
               '        with mock.patch.object(os, "open", side_effect=o):\n'
               '            run()\n'
               '    def test_b(self):\n'
               '        with mock.patch("builtins.open", side_effect=w):\n'
               '            run()\n')
        self.assertEqual(blind_watches(src)[0], [(6, "test_b")])

    def test_a_reason_on_the_patching_line_lets_it_pass_and_a_bare_marker_does_not(self):
        given = 'def test_x():\n    with mock.patch("builtins.open", w):  # file-watch-ok: the code reads with open()\n        run()\n'
        bare = 'def test_x():\n    with mock.patch("builtins.open", w):  # file-watch-ok:\n        run()\n'
        self.assertEqual(blind_watches(given)[0], [])
        self.assertEqual(blind_watches(bare)[0], [(2, "test_x")])

    def test_a_patch_of_another_modules_open_is_not_read_as_a_file_call(self):
        src = 'def test_x():\n    with mock.patch.object(webbrowser, "open"), mock.patch("shelve.open"):\n        run()\n'
        self.assertEqual(blind_watches(src), ([], 0))


class ThisFolder(unittest.TestCase):

    def test_no_test_here_watches_a_file_call_only_through_the_plain_open_call(self):
        names = sorted(n for n in os.listdir(HERE)
                       if n.endswith(".py") and (n.startswith("test_") or n.endswith("_test.py")))
        self.assertIn(os.path.basename(__file__), names, "the folder read is not the one this file is in")
        blind, seen = [], 0
        for name in names:
            with open(os.path.join(HERE, name), encoding="utf-8") as f:
                found, count = blind_watches(f.read(), name)
            seen += count
            blind.extend("%s:%d in %s" % (name, line, unit) for line, unit in found)
        # The folder's tests patch os.open in several places, so a reading that sees none is broken.
        self.assertGreater(seen, 0, "no patch of any open call was found in %d test files" % len(names))
        self.assertEqual(blind, [], "these watch a file call only through builtins.open or io.open, which the"
                         " scripts here seldom use: patch os.open in the same test too, or say on the line"
                         " why the plain call is the one the code uses, with  # file-watch-ok: <reason>")


if __name__ == "__main__":
    unittest.main()
