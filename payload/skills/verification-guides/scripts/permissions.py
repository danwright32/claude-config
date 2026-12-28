import contextlib
import os
import stat
import unittest
import uuid


def _open(path, flags):
    os.close(os.open(path, flags))


def _make_entry(folder):
    entry = os.path.join(folder, ".permission-probe-%s" % uuid.uuid4().hex)
    os.mkdir(entry)
    os.rmdir(entry)


def _look_into(folder):
    try:
        os.stat(os.path.join(folder, ".permission-probe-%s" % uuid.uuid4().hex))
    except FileNotFoundError:
        pass


def _run(path):
    if not os.access(path, os.X_OK, effective_ids=os.access in os.supports_effective_ids):
        raise PermissionError(13, "not executable", path)


FILE_PROBES = (
    (stat.S_IRUSR, "reads", lambda path: _open(path, os.O_RDONLY)),
    (stat.S_IWUSR, "writes", lambda path: _open(path, os.O_WRONLY | os.O_APPEND)),
    (stat.S_IXUSR, "runs", _run),
)
FOLDER_PROBES = (
    (stat.S_IRUSR, "lists", os.listdir),
    (stat.S_IWUSR, "makes an entry in", _make_entry),
    (stat.S_IXUSR, "looks into", _look_into),
)


def probes_for(path, mode):
    table = FOLDER_PROBES if stat.S_ISDIR(os.stat(path).st_mode) else FILE_PROBES
    return [(what, probe) for bit, what, probe in table if not mode & bit]


def allowed(what, path, probe):
    try:
        probe(path)
    except PermissionError:
        return False
    return True


@contextlib.contextmanager
def taken_away(path, mode):
    probes = probes_for(path, mode)
    if not probes:
        raise ValueError("mode %03o takes nothing away from the owner of %s, so nothing a test does there"
                         " could fail for want of a permission" % (mode, path))
    before = stat.S_IMODE(os.stat(path).st_mode)
    os.chmod(path, mode)
    try:
        still = [what for what, probe in probes if allowed(what, path, probe)]
        if still:
            done = "%s and %s" % (", ".join(still[:-1]), still[-1]) if len(still) > 1 else still[0]
            raise unittest.SkipTest(
                "UNMEASURED, not passed: this user (uid %d) %s %s though its mode is %03o, so the failure this"
                " test needs cannot be made here" % (os.geteuid(), done, path, mode))
        yield
    finally:
        os.chmod(path, before)
