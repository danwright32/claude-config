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

WHAT IT CANNOT DO: reach an open that is waiting at an unheld pipe once the suite itself has removed
that pipe, since no path leads to it any more. A suite that removes an unheld pipe by hand lets go
of whatever waits there first, as it had to before there was a keeper.

The keeper is no child of the shell that asked for it, so its end is no signal to that shell, and
it keeps none of the caller's descriptors or output open, so no capture or pipe of the caller waits
for it. With FIFO_GATE_LOG naming a file, it appends one line per pipe when the pipe leaves its
care: held or unheld, the seconds the pipe lived, its limit, what ended it (limit, owner or
removed) and its path, tab separated. That is how the time a suite's pipes live is measured
against their limit.

A failure prints one line starting "fifo gate: " on stderr and exits 1, with every pipe this call
made removed again.
"""
import os
import stat
import sys
import time

TICK = 0.05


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


def keep(kept, mode, limit, owner):
    began = time.monotonic()
    ended = 'limit'
    while kept:
        if time.monotonic() - began >= limit:
            break
        if owner_gone(owner):
            ended = 'owner'
            break
        for entry in list(kept):
            path, ident, fd = entry
            if identity(path) != ident:
                if fd is not None:
                    os.close(fd)
                kept.remove(entry)
                note(mode, time.monotonic() - began, limit, 'removed', path)
        time.sleep(TICK)
    for path, ident, fd in kept:
        try:
            if identity(path) == ident:
                if fd is None:
                    # Opened for both, which never waits, and is the other side every open waiting
                    # at this pipe was waiting for.
                    fd = os.open(path, os.O_RDWR | os.O_NONBLOCK)
                os.unlink(path)
        except OSError:
            pass
        if fd is not None:
            os.close(fd)
        note(mode, time.monotonic() - began, limit, ended, path)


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
        kept.append((path, ident, fd))
    try:
        child = os.fork()
    except OSError:
        refuse('no keeper could be started for %s' % ' '.join(paths), made)
    if child:
        # The keeper has every pipe already, so the caller is answered at once.
        os._exit(0)
    os.setsid()
    null = os.open(os.devnull, os.O_RDWR)
    for fd in (0, 1, 2):
        os.dup2(null, fd)
    if null > 2:
        os.close(null)
    keep(kept, mode, limit, owner)
    os._exit(0)


def main():
    if sys.argv[1:2] != ['make']:
        refuse('the keeper takes make <limit seconds> <owner pid> [--unheld] <path>...')
    make(sys.argv[2:])


if __name__ == '__main__':
    main()
