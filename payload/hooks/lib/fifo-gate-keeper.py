#!/usr/bin/env python3
"""The keeper of a suite's named pipes: it makes them, and it ends every wait at them by a limit
(claude-config#5036). fifo_gate_make in lib/fifo-gate.sh runs it, and a Python suite runs it itself.

    fifo-gate-keeper.py make <limit seconds> <owner pid> [--unheld] <path>...

Each path is made a named pipe (one already there is kept), one keeper process is started for them,
and the call returns once that keeper has them, so nothing the caller does next comes before it.

A HELD pipe, the default, is open for reading and writing in the keeper from before the call
returns until the pipe's end. No open of it waits for another side, whoever opens it and however: a
shell's redirection, a program, a file the suite never wrote. A line written into it stays until
somebody reads it. A read of it that nothing answers ends when the keeper closes it.

An UNHELD pipe is left as a plain pipe is, for a test that needs an open to wait for the other
side. The keeper bounds that wait by opening the pipe itself at the pipe's end, which lets every
open waiting there return.

A pipe's END is the limit, counted from when it was made, or its owner (the shell that made it)
being gone, whichever comes first. At its end the keeper opens the pipe if it does not hold it,
removes it and closes it: an open still waiting returns, a read gets end of file, a write is
refused, and a later open finds no pipe to wait at. A pipe that is removed or replaced before its
end leaves the keeper's care, so nothing put at that path afterwards is touched, and a keeper with
no pipe left ends.

An open waiting at an unheld pipe is reached even after the suite removes the pipe
(claude-config#5053). Once nothing has the pipe open, its path is the only way to it, so the keeper
gives each unheld pipe a second name, a hard link in a folder of its own: FIFO_GATE_KEEPER_DIR, else
fifo-gate-keeper in this user's own temp folder, whatever TMPDIR says, so a suite that removes the
folder TMPDIR names does not remove the second name with it. Only macOS names that folder; where the
system names none, the folder is under the temp folder TMPDIR names, and a suite that removes that
folder removes the second name too. The folder is the user's and mode 0700,
or it is not used. When the pipe's path no longer names it and no name is left but keepers' second
names (one pipe made twice has two), the suite has removed the pipe: the keeper opens it through
its own second name at once, which lets every open waiting there return, and closes, so the pipe
leaves its care within a tick, as a removed pipe always has. A pipe
renamed meanwhile still has a name, so it stays in care until its end and is let go through the
second name then. A pipe that cannot be linked (on another device than the folder, or a folder that
cannot be used) keeps the old way, where a wait at it once it is removed has nothing to end it, and
the keeper writes "unlinkable" for it to FIFO_GATE_LOG.

One open and close does not always let a waiting reader go (claude-config#5909). On macOS a close
that lands while the reader is waking from its open leaves it in a read that never gets end of file.
So after letting an unheld pipe go the keeper looks each tick, through the second name or the path
where there is none, for a process that still has it open to read. Each look opens the pipe to write
and closes it, which gives that reader its end of file, and the name is removed once no reader is
left or SETTLE_S seconds have passed.

The keeper removes its second names at every end it can see: the limit, the owner gone, every pipe
gone, and TERM, INT or HUP, which end a keeper's pipes, held or unheld, as its limit would. A kill
it cannot see leaves them, so each keeper of unheld pipes holds an exclusive lock on a file of its
own in that folder, which lists its pipes, and every make, held or unheld, first sweeps the folder:
a lock it can take belongs to a keeper that is gone, and for each pipe of that keeper the sweep does
what the keeper would have done by now (lets it go through its second name once no name but
keepers' is left, its limit has passed or its owner is gone, and writes "swept" to the
FIFO_GATE_LOG that keeper was given), then removes the lock once no name of it is left. A lock
whose list cannot be read lets go only pipes with no name left. A keeper takes its lock before the
file has the name a sweep looks for, so no sweep takes a live keeper's lock, and a sweep touches
only the names a keeper writes (k<pid>-<8 hex>.lock, the same under a starting name, and
k<pid>-<8 hex>.<n>), so whatever else is in the folder is left alone.

The keeper is no child of the shell that asked for it, so its end is no signal to that shell, and
it keeps none of the caller's descriptors or output open, so no capture or pipe of the caller waits
for it. With FIFO_GATE_LOG naming a file, it appends one line per pipe when the pipe leaves its
care: held or unheld, the seconds the pipe lived, its limit, what ended it (limit, owner, removed,
signal, or swept for a keeper that was killed) and its path, tab separated, and one line with
unlinkable in place of what ended it for a pipe that gets no second name. That is how the time a
suite's pipes live is measured against their limit.

A failure prints one line starting "fifo gate: " on stderr and exits 1, with every pipe this call
made removed again.
"""
import fcntl
import json
import os
import re
import signal
import stat
import sys
import tempfile
import time

TICK = 0.05
SETTLE_S = 10
LOCK = '.lock'
STARTING = '.lock.tmp'
# The only names the keeper writes in its folder, and so the only ones a sweep touches: a keeper's
# lock (k<pid>-<8 hex>.lock), that lock under its starting name, and its second names
# (k<pid>-<8 hex>.<n>). Whatever else is in the folder is somebody else's.
LOCK_NAME = re.compile(r'k[0-9]+-[0-9a-f]{8}\.lock')
STARTING_NAME = re.compile(r'\.k[0-9]+-[0-9a-f]{8}\.lock\.tmp')
LINK_NAME = re.compile(r'k[0-9]+-[0-9a-f]{8}\.[0-9]+')
# A lock file still under its starting name belongs to a keeper killed inside its own make, which
# takes far less than this.
STARTING_STALE_S = 60
# confstr's name for this user's own temp folder on macOS, which Python has no constant for.
DARWIN_USER_TEMP_DIR = 65537


def refuse(text, made=()):
    for path in made:
        try:
            os.unlink(path)
        except OSError:
            pass
    sys.stderr.write('fifo gate: %s\n' % text)
    sys.exit(1)


def close_inherited():
    """Closes every descriptor past stderr that the caller left open, a suite's held pipes among
    them: one kept here would hold that pipe open for as long as this keeper lives."""
    try:
        fds = [int(name) for name in os.listdir('/dev/fd')]
    except (OSError, ValueError):
        fds = list(range(3, 256))
    for fd in fds:
        if fd > 2:
            try:
                os.close(fd)
            except OSError:
                pass


def fill_standard():
    """Leaves descriptors 0 to 2 open, on the null device where the caller had one closed, so no
    pipe opened next lands on one of them and is then replaced."""
    while True:
        fd = os.open(os.devnull, os.O_RDWR)
        if fd > 2:
            os.close(fd)
            return


def identity(path):
    """The device and inode of the named pipe at PATH, or None when no named pipe is there."""
    try:
        st = os.stat(path)
    except OSError:
        return None
    return (st.st_dev, st.st_ino) if stat.S_ISFIFO(st.st_mode) else None


def other_names(link, ident):
    """How many names the pipe has besides the second names in the keeper's folder, LINK among
    them, which are every keeper's that holds it: 0 once the suite has removed every name of its
    own. None where LINK no longer names that pipe."""
    try:
        st = os.stat(link)
    except OSError:
        return None
    if (st.st_dev, st.st_ino) != ident:
        return None
    if st.st_nlink == 1:
        return 0
    folder = os.path.dirname(link)
    try:
        ours = sum(1 for name in os.listdir(folder)
                   if LINK_NAME.fullmatch(name) and identity(os.path.join(folder, name)) == ident)
    except OSError:
        ours = 1
    return max(st.st_nlink - max(ours, 1), 0)


def owner_gone(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return True
    except OSError:
        return False
    return False


def note(mode, lived, limit, ended, path, target=None):
    """Appends one line to TARGET, else to FIFO_GATE_LOG."""
    target = target or os.environ.get('FIFO_GATE_LOG')
    if not target:
        return
    try:
        with open(target, 'a', encoding='utf-8', errors='replace') as fh:
            fh.write('%s\t%.3f\t%d\t%s\t%s\n' % (mode, lived, limit, ended, path))
    except OSError:
        # The log is a measurement somebody asked for; the keeper has nowhere to say it failed, and
        # ending the pipes on time matters more than the line.
        pass


def unlink_quietly(path):
    try:
        os.unlink(path)
    except OSError:
        pass


def keeper_folder():
    named = os.environ.get('FIFO_GATE_KEEPER_DIR')
    if named:
        return named
    try:
        base = os.confstr(DARWIN_USER_TEMP_DIR)
    except (ValueError, OSError):
        base = None
    return os.path.join(base or tempfile.gettempdir(), 'fifo-gate-keeper')


def usable_folder(folder, make=True):
    """Answers whether FOLDER is this user's own, a real folder and closed to everybody else, which
    a folder second names are kept in and swept from has to be; with MAKE, makes it first where it
    is not there."""
    try:
        if make:
            os.mkdir(folder, 0o700)
    except FileExistsError:
        pass
    except OSError:
        return False
    try:
        st = os.lstat(folder)
    except OSError:
        return False
    return stat.S_ISDIR(st.st_mode) and st.st_uid == os.getuid() and not st.st_mode & 0o077


def reader_left(name):
    """Whether any process still has the pipe NAME names open to read. The look is an open to write
    and its close, so it also gives end of file to a reader that missed it (claude-config#5909)."""
    try:
        fd = os.open(name, os.O_WRONLY | os.O_NONBLOCK)
    except OSError:
        return False
    os.close(fd)
    return True


def settled(name, until):
    """Removes NAME once no reader is left at its pipe, or at UNTIL, and answers whether it did."""
    if time.monotonic() < until and reader_left(name):
        return False
    unlink_quietly(name)
    return True


def let_go(path, ident, fd, link):
    """Ends one pipe's care: opens it, through the second name where it has one, unless it is held
    already, which lets every open waiting at it return; removes PATH while PATH still names it;
    then closes. Opened for both, the open never waits. Returns the names the caller is to settle,
    each with the time to stop at. A pipe with no second name is settled here, by its path."""
    until = time.monotonic() + SETTLE_S
    try:
        if fd is None and link and identity(link) == ident:
            fd = os.open(link, os.O_RDWR | os.O_NONBLOCK)
        elif fd is None and identity(path) == ident:
            os.close(os.open(path, os.O_RDWR | os.O_NONBLOCK))
            while time.monotonic() < until and reader_left(path):
                time.sleep(TICK)
        if identity(path) == ident:
            os.unlink(path)
    except OSError:
        pass
    if fd is not None:
        os.close(fd)
    return [(link, until)] if link else []


def settle(names):
    while names:
        names = [entry for entry in names if not settled(*entry)]
        if names:
            time.sleep(TICK)


def record_bytes(owner, limit, paths, log):
    """The list a keeper writes into its lock. A path that is not UTF-8 reaches Python holding a lone
    surrogate, and has to come back as the same path for the sweep to act on the pipe made."""
    return json.dumps({'owner': owner, 'limit': limit, 'began': time.time(), 'paths': paths,
                       'log': log}).encode('utf-8', 'surrogatepass')


def read_record(fd):
    """The list a keeper wrote into its lock, or None where it cannot be read as one."""
    try:
        record = json.loads(os.read(fd, 1 << 20).decode('utf-8', 'surrogatepass'))
        if (isinstance(record['owner'], int) and record['owner'] > 1
                and isinstance(record['limit'], int) and record['limit'] > 0
                and isinstance(record['began'], (int, float))
                and isinstance(record['paths'], list) and all(isinstance(p, str) for p in record['paths'])
                and isinstance(record.get('log') or '', str)):
            return record
    except (OSError, ValueError, KeyError, TypeError):
        pass
    return None


def sweep(folder):
    """Ends what keepers killed outright left in FOLDER, as each would have ended it by now: a pipe
    whose every name but the keepers' is gone, and, once its limit has passed or its owner is gone,
    every other. A lock whose keeper lives cannot be taken, so it is passed over, and nothing but
    the keeper's own names is touched. A lock whose list cannot be read lets go only the pipes
    with no name left, so nothing is ended early, and stays until none of its names is left."""
    try:
        names = os.listdir(folder)
    except OSError:
        return
    for name in names:
        starting = bool(STARTING_NAME.fullmatch(name))
        if not starting and not LOCK_NAME.fullmatch(name):
            continue
        lock = os.path.join(folder, name)
        try:
            fd = os.open(lock, os.O_RDWR | os.O_NOFOLLOW)
        except OSError:
            continue
        try:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError:
                continue
            if starting:
                if time.time() - os.fstat(fd).st_mtime >= STARTING_STALE_S:
                    unlink_quietly(lock)
                continue
            stem = name[:-len(LOCK)]
            record = read_record(fd)
            paths = record['paths'] if record else []
            ended = bool(record) and (time.time() - record['began'] >= record['limit'] or owner_gone(record['owner']))
            left = 0
            for link_name in names:
                if not (LINK_NAME.fullmatch(link_name) and link_name.startswith(stem + '.')):
                    continue
                index = int(link_name[len(stem) + 1:])
                path = paths[index] if index < len(paths) else None
                link = os.path.join(folder, link_name)
                ident = identity(link)
                if ident is None:
                    continue
                if other_names(link, ident) and not ended:
                    left += 1
                    continue
                settle(let_go(path or link, ident, None, link))
                if record:
                    note('unheld', time.time() - record['began'], record['limit'], 'swept', path or link,
                         record.get('log'))
            if not left:
                unlink_quietly(lock)
        finally:
            os.close(fd)


def write_all(fd, data):
    while data:
        data = data[os.write(fd, data):]


def second_names(kept, limit, owner):
    """Gives each unheld pipe in KEPT a second name in the keeper's folder, under a lock taken for
    the keeper. Returns the lock's descriptor and path, or None where no pipe could be given one.
    Each pipe that gets none is written to FIFO_GATE_LOG as unlinkable."""
    folder = keeper_folder()
    lock = None
    if usable_folder(folder):
        sweep(folder)
        stem = 'k%d-%s' % (os.getpid(), os.urandom(4).hex())
        starting = os.path.join(folder, '.%s%s' % (stem, STARTING))
        final = os.path.join(folder, stem + LOCK)
        fd = None
        try:
            # Locked as it is made where the system can, and the lock waited for otherwise: a sweep
            # that took it first holds it only to find it is not stale.
            fd = os.open(starting, os.O_RDWR | os.O_CREAT | os.O_EXCL | getattr(os, 'O_EXLOCK', 0), 0o600)
            fcntl.flock(fd, fcntl.LOCK_EX)
            # Whole paths, the log's too: a sweep runs in another folder.
            log = os.environ.get('FIFO_GATE_LOG')
            write_all(fd, record_bytes(owner, limit, [os.path.abspath(entry[0]) for entry in kept],
                                       os.path.abspath(log) if log else None))
            os.rename(starting, final)
            lock = (fd, final)
        except OSError:
            unlink_quietly(starting)
            if fd is not None:
                os.close(fd)
    for index, entry in enumerate(kept):
        if lock:
            link = os.path.join(os.path.dirname(lock[1]), '%s.%d' % (stem, index))
            try:
                os.link(entry[0], link)
                if identity(link) == entry[1]:
                    entry[3] = link
                else:
                    unlink_quietly(link)
            except OSError:
                pass
        if entry[3] is None:
            note('unheld', 0, limit, 'unlinkable', entry[0])
    if lock and not any(entry[3] for entry in kept):
        unlink_quietly(lock[1])
        os.close(lock[0])
        lock = None
    return lock


class Stopped(Exception):
    pass


# A stop asked for while a pipe is being let go is kept for the next tick, so no pipe is left half
# let go, its second name with it.
STOP = {'asked': False, 'now': True}
STOPS = (signal.SIGTERM, signal.SIGINT, signal.SIGHUP)


def stop(signum, frame):
    STOP['asked'] = True
    if STOP['now']:
        raise Stopped()


def gone(entry):
    """Whether a pipe has left the keeper's care before its end: its path no longer names it and,
    where it has a second name, no name but the keepers' is left."""
    path, ident, fd, link = entry
    if identity(path) == ident:
        return False
    if link:
        left = other_names(link, ident)
        if left is not None:
            return left == 0
        entry[3] = None
    return True


def keep(kept, mode, limit, owner, lock):
    began = time.monotonic()
    ended = 'limit'
    names = []
    try:
        while kept or names:
            if STOP['asked']:
                raise Stopped()
            if time.monotonic() - began >= limit:
                break
            if owner_gone(owner):
                ended = 'owner'
                break
            for entry in list(kept):
                if gone(entry):
                    STOP['now'] = False
                    kept.remove(entry)
                    names += let_go(*entry)
                    STOP['now'] = True
                    note(mode, time.monotonic() - began, limit, 'removed', entry[0])
            STOP['now'] = False
            names = [entry for entry in names if not settled(*entry)]
            STOP['now'] = True
            time.sleep(TICK)
    except Stopped:
        ended = 'signal'
    finally:
        STOP['now'] = False
        for entry in kept:
            names += let_go(*entry)
            note(mode, time.monotonic() - began, limit, ended, entry[0])
        settle(names)
        if lock:
            unlink_quietly(lock[1])


def make(args):
    mode = 'held'
    if args[2:3] == ['--unheld']:
        mode, args = 'unheld', args[:2] + args[3:]
    if len(args) < 3 or not args[0].isdigit() or not args[1].isdigit() or int(args[0]) < 1 or int(args[1]) < 2:
        refuse('the keeper takes make <limit seconds> <owner pid> [--unheld] <path>..., not: %s' % ' '.join(args))
    limit, owner, paths = int(args[0]), int(args[1]), args[2:]
    close_inherited()
    fill_standard()
    kept, made = [], []
    for path in paths:
        try:
            os.mkfifo(path)
            made.append(path)
        except FileExistsError:
            pass
        except OSError:
            refuse("could not make the pipe '%s'" % path, made)
        ident = identity(path)
        if ident is None:
            refuse("could not make the pipe '%s'" % path, made)
        fd = None
        if mode == 'held':
            try:
                fd = os.open(path, os.O_RDWR | os.O_NONBLOCK)
            except OSError:
                refuse("could not hold the pipe '%s' open" % path, made)
        kept.append([path, ident, fd, None])
    if mode == 'unheld':
        lock = second_names(kept, limit, owner)
    else:
        lock = None
        if usable_folder(keeper_folder(), make=False):
            sweep(keeper_folder())
    try:
        child = os.fork()
    except OSError:
        refuse('no keeper could be started for %s' % ' '.join(paths),
               made + [entry[3] for entry in kept if entry[3]] + ([lock[1]] if lock else []))
    if child:
        # The keeper has every pipe already, so the caller is answered at once. Its lock is the
        # keeper's from here: the lock belongs to the open file, which the keeper shares.
        os._exit(0)
    os.setsid()
    for signum in STOPS:
        signal.signal(signum, stop)
    null = os.open(os.devnull, os.O_RDWR)
    for fd in (0, 1, 2):
        os.dup2(null, fd)
    if null > 2:
        os.close(null)
    keep(kept, mode, limit, owner, lock)
    os._exit(0)


def main():
    if sys.argv[1:2] != ['make']:
        refuse('the keeper takes make <limit seconds> <owner pid> [--unheld] <path>...')
    make(sys.argv[2:])


if __name__ == '__main__':
    main()
