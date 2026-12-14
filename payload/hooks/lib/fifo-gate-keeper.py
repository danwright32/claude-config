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
folder TMPDIR names does not remove the second name with it. The folder is the user's and mode 0700,
or it is not used. When the second name is the last one left, the suite has removed the pipe: the
keeper opens it through that name at once, which lets every open waiting there return, removes the
name and closes, so the pipe leaves its care within a tick, as a removed pipe always has. A pipe
renamed meanwhile still has a name, so it stays in care until its end and is let go through the
second name then. A pipe that cannot be linked (on another device than the folder, or a folder that
cannot be used) keeps the old way, where a wait at it once it is removed has nothing to end it, and
the keeper writes "unlinkable" for it to FIFO_GATE_LOG.

The keeper removes its second names at every end it can see: the limit, the owner gone, every pipe
gone, and TERM, INT or HUP. A kill it cannot see leaves them, so each keeper holds an exclusive lock
on a file of its own in that folder, which lists its pipes, and every make first sweeps the folder:
a lock it can take belongs to a keeper that is gone, and for each pipe of that keeper the sweep does
what the keeper would have done by now (lets it go through its second name once that is its last
name, its limit has passed or its owner is gone, and writes "swept" to FIFO_GATE_LOG), then removes
the lock once no name of it is left. A keeper takes its lock before the file has the name a sweep
looks for, so no sweep takes a live keeper's lock.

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
import signal
import stat
import sys
import tempfile
import time

TICK = 0.05
LOCK = '.lock'
STARTING = '.lock.tmp'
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


def names_left(path):
    """How many names the file at PATH has, or 0 when there is none."""
    try:
        return os.stat(path).st_nlink
    except OSError:
        return 0


def owner_gone(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return True
    except OSError:
        return False
    return False


def note(mode, lived, limit, ended, path):
    target = os.environ.get('FIFO_GATE_LOG')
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


def let_go(path, ident, fd, link):
    """Ends one pipe's care: opens it, through the second name where it has one, unless it is held
    already, which lets every open waiting at it return; removes PATH while PATH still names it and
    the second name; then closes. Opened for both, the open never waits."""
    try:
        if fd is None:
            where = link if link and identity(link) == ident else path if identity(path) == ident else None
            if where:
                fd = os.open(where, os.O_RDWR | os.O_NONBLOCK)
        if identity(path) == ident:
            os.unlink(path)
    except OSError:
        pass
    if link:
        unlink_quietly(link)
    if fd is not None:
        os.close(fd)


def sweep(folder):
    """Ends what keepers killed outright left in FOLDER, as each would have ended it by now. A lock
    whose keeper lives cannot be taken, so it is passed over."""
    try:
        names = os.listdir(folder)
    except OSError:
        return
    for name in names:
        starting = name.startswith('.') and name.endswith(STARTING)
        if not starting and (name.startswith('.') or not name.endswith(LOCK)):
            continue
        lock = os.path.join(folder, name)
        try:
            fd = os.open(lock, os.O_RDWR)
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
            try:
                record = json.loads(os.read(fd, 1 << 20).decode('utf-8'))
                owner, limit, began, paths = record['owner'], record['limit'], record['began'], record['paths']
            except (OSError, ValueError, KeyError, TypeError):
                # Unread, so each name of it is let go now rather than kept for ever.
                owner, limit, began = 0, 0, time.time()
                paths = [None] * (1 + max([int(n[len(stem) + 1:]) for n in names
                                           if n.startswith(stem + '.') and n[len(stem) + 1:].isdigit()] or [-1]))
            done = owner == 0 or time.time() - began >= limit or owner_gone(owner)
            left = 0
            for index, path in enumerate(paths):
                link = os.path.join(folder, '%s.%d' % (stem, index))
                ident = identity(link)
                if ident is None:
                    continue
                if not done and names_left(link) > 1:
                    left += 1
                    continue
                let_go(path or link, ident, None, link)
                note('unheld', time.time() - began, limit, 'swept', path or link)
            if not left:
                unlink_quietly(lock)
        finally:
            os.close(fd)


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
            fd = os.open(starting, os.O_RDWR | os.O_CREAT | os.O_EXCL, 0o600)
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            os.write(fd, json.dumps({'owner': owner, 'limit': limit, 'began': time.time(),
                                     'paths': [entry[0] for entry in kept]}).encode('utf-8'))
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
    where it has a second name, that is the last name it has."""
    path, ident, fd, link = entry
    if link:
        left = names_left(link)
        if left:
            return left == 1
        entry[3] = None
    return identity(path) != ident


def keep(kept, mode, limit, owner, lock):
    began = time.monotonic()
    ended = 'limit'
    try:
        while kept:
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
                    let_go(*entry)
                    STOP['now'] = True
                    note(mode, time.monotonic() - began, limit, 'removed', entry[0])
            time.sleep(TICK)
    except Stopped:
        ended = 'signal'
    finally:
        STOP['now'] = False
        for entry in kept:
            let_go(*entry)
            note(mode, time.monotonic() - began, limit, ended, entry[0])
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
