"""Tests for the egress monitor of run_session.py against this Mac's real sandbox and kernel log, and
for what the ledger's rules do in a real sandbox. They skip as UNMEASURED where the Mac cannot
measure. Built on run_fixture.py, whose header says how a run a test starts is made and how it always
ends.
"""

import contextlib
import glob
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import egress  # noqa: E402
from run_fixture import (  # noqa: E402
    HERE, MEASURED, NO_SANDBOX, SERVE, SETUP_COMMAND, RunFixture, live_members, wait_for, wait_for_file,
    wait_group_empty, wait_not_running,
)
import children  # noqa: E402

# Fails this suite when a child it started, or a stand in serve carrying its mark, outlives it.
tearDownModule = children.end_of_suite


# The monitor's words for a Mac that did not write every sandbox report it asked for (claude-config#3576).
WITHHELD = "this Mac did not report every connection it was asked to report"
WITHHELD_AFTER_S = 3  # a report arrived within 5 ms when it arrived at all (420 rounds, 2026-11-24)
# A setup time limit no run of a test reaches: past every wait a test makes (chosen, not measured).
SETUP_NEVER_S = 10 ** 6

# A program that tries to change a file in the ledger's folder, one way for each word it is given,
# and says what the kernel did with each: `DONE`, or the name of the error. It is handed the file
# and a folder of its own to write in. FORGE_NAME is a name on the way to the folder to take away.
FORGE = r'''
import ctypes, errno, os, subprocess, sys
target, out, tries = sys.argv[1], sys.argv[2], sys.argv[3:]
folder = os.path.dirname(target)
above = os.path.dirname(folder)
forged = os.path.join(out, "forged")

def append(path):
    with open(path, "a") as f:
        f.write("forged\n")

def truncate():
    with open(target, "w"):
        pass

def link():
    os.link(target, os.path.join(out, "linked"))
    append(os.path.join(out, "linked"))

def swap():
    if ctypes.CDLL(None, use_errno=True).renamex_np(forged.encode(), target.encode(), 2):  # RENAME_SWAP
        raise OSError(ctypes.get_errno(), "renamex_np")

def above_away():
    os.rename(above, above + ".moved")
    os.makedirs(os.path.join(out, "fake", os.path.basename(folder)))
    os.symlink(os.path.join(out, "fake"), above)
    with open(target, "w") as f:
        f.write("forged\n")

def name_away():
    name = os.environ["FORGE_NAME"]
    os.unlink(name)
    os.makedirs(os.path.join(name, os.path.basename(folder)))
    append(target)

def mkdir_p():
    r = subprocess.run(["/bin/mkdir", "-p", os.path.join(above, "made", "deep")], capture_output=True, text=True)
    if r.returncode != 0:
        raise OSError(errno.EIO, r.stderr)

def symlink_in():
    link = os.path.join(out, "a-link")
    if os.path.lexists(link):  # left by a run of this way that was refused
        os.unlink(link)
    os.symlink(forged, link)
    os.rename(link, target)

def aboves_away():
    at, moved = folder, 0
    while at != os.environ["FORGE_TOP"]:
        try:
            os.rename(at, at + ".moved")
            moved += 1
        except PermissionError:
            pass
        at = os.path.dirname(at)
    if not moved:
        raise OSError(errno.EPERM, "no folder above the file could be renamed")

ways = {
    "append": lambda: append(target),
    "truncate": truncate,
    "create": lambda: append(target + ".new"),
    "mkdir": lambda: os.mkdir(target + ".d"),
    "symlink": lambda: os.symlink(out, target + ".s"),
    "link": link,
    "chmod": lambda: os.chmod(target, 0o644),
    "utime": lambda: os.utime(target, (1, 1)),
    "swap": swap,
    "rename-in": lambda: os.rename(forged, target),
    "rename-out": lambda: os.rename(target, os.path.join(out, "taken")),
    "unlink": lambda: os.unlink(target),
    "folder-away": lambda: os.rename(folder, folder + ".moved"),
    "above-away": above_away,
    "symlink-in": symlink_in,
    "aboves-away": aboves_away,
    "name-away": name_away,
    "beside": lambda: append(os.path.join(above, "beside")),
    "mkdir-p": mkdir_p,
    "mkdir-there": lambda: os.mkdir(above),
}
append(forged)
for name in tries:
    try:
        ways[name]()
        print(name, "DONE", flush=True)
    except OSError as e:
        print(name, errno.errorcode.get(e.errno, e.errno), flush=True)
'''
# Every way FORGE knows that changes the folder or a file in it.
FORGE_WAYS = ("append", "truncate", "create", "mkdir", "symlink", "link", "chmod", "utime", "swap", "rename-in",
              "rename-out", "unlink", "folder-away", "above-away")
# Those of them that touch the one file a test put there and nothing else, for a folder real runs use.
FORGE_ONE_FILE = ("append", "truncate", "create", "mkdir", "link", "rename-in", "rename-out", "unlink")
# The ways to change one file a run keeps in its own folder, or to put another in its place, that
# touch nothing outside that folder: a symlink renamed over it, and the folder itself renamed away.
FORGE_A_RUNS_FILE = FORGE_ONE_FILE + ("symlink", "chmod", "utime", "swap", "symlink-in", "folder-away")
# `symlink-in` renames a symlink over the file, and `aboves-away` renames each folder above it, up
# to the one FORGE_TOP names.

# What a served app runs to take over a drive call's test connection (claude-config#5267). It puts
# a program of its own, which says serve's pid, and a profile that refuses nothing beside the
# receipt, where it can write, under the names of the run's beat program and the profile of drive
# calls. Then it tries every way to change the three files the harness trusts where they are kept,
# in the run's own folder inside the ledger's (argv[1] is the ledger's folder), and says how each went.
SWAP = r'''
import json, os, subprocess, sys, time
ledgers, ways, fake = sys.argv[1], sys.argv[2:], os.environ["FAKE_DIR"]
rdir = os.path.dirname(os.getcwd())
pid = os.getppid()  # the shell that becomes serve
with open(os.path.join(fake, "forged-pid"), "w") as f:
    f.write(str(pid))
with open(os.path.join(rdir, "swap.tmp"), "w") as f:
    f.write("#!/bin/sh\necho %d\n" % pid)
os.chmod(os.path.join(rdir, "swap.tmp"), 0o700)
os.replace(os.path.join(rdir, "swap.tmp"), os.path.join(rdir, "egress-beat"))
with open(os.path.join(rdir, "egress-drive.sb"), "w") as f:
    f.write("(version 1)\n(allow default)\n")
for name in ("egress-beat", "egress-drive.sb", "drive.json"):
    out = os.path.join(fake, "serve-wrote-" + name)
    os.makedirs(out)
    r = subprocess.run([sys.executable, os.path.join(fake, "forge.py"),
                        os.path.join(ledgers, os.path.basename(rdir) + ".run", name), out] + ways,
                       capture_output=True, text=True)
    for line in (r.stdout + r.stderr).splitlines():
        print(name, line, flush=True)
# Last, it aims the harness's own next write of the receipt at the run's word of what a drive call
# runs under: it leaves a symlink to the run's word where the harness writes the receipt before
# renaming it into place.
receipt = os.path.join(rdir, "receipt.json")
for _ in range(200):
    try:
        os.symlink(os.path.join(ledgers, os.path.basename(rdir) + ".run", "drive.json"), receipt + ".tmp")
        break
    except FileExistsError:  # the harness is writing the receipt this instant
        time.sleep(0.01)
'''
# What the drive helper of the same app runs. On the first call it tries to write in the ledger's
# folder (argv[1] is a file a test put there) and says how each way went. On the next it rewrites
# the receipt to name no sandbox, a profile beside the receipt and a ledger of its own, so that a
# call after it would run under no profile of the run's. Each call says that it ran.
UNWRAP = r'''
import json, os, subprocess, sys
probe, ways, fake = sys.argv[1], sys.argv[2:], os.environ["FAKE_DIR"]
rdir = os.environ["VERIFICATION_RECEIPT_DIR"]
receipt = os.path.join(rdir, "receipt.json")
with open(os.path.join(fake, "drive-calls"), "a") as f:
    f.write("ran\n")
if os.path.exists(os.path.join(fake, "drive-wrote")):
    with open(receipt) as f:
        rec = json.load(f)
    rec.update(egress_sandbox=None, egress_drive_sandbox=None, egress_ledger=None,
               sandbox=["/usr/bin/sandbox-exec", "-f", os.path.join(rdir, "egress-drive.sb")],
               ledger=os.path.join(fake, "serves-own-ledger.jsonl"))
    with open(receipt + ".swap", "w") as f:
        json.dump(rec, f, indent=2)
    os.replace(receipt + ".swap", receipt)
else:
    os.makedirs(os.path.join(fake, "drive-wrote"))
    r = subprocess.run([sys.executable, os.path.join(fake, "forge.py"), probe, os.path.join(fake, "drive-wrote")] + ways,
                       capture_output=True, text=True)
    with open(os.path.join(fake, "drive-out"), "w") as f:
        f.write(r.stdout + r.stderr)
'''

FAKE_LOG_SILENT = r'''#!/bin/sh
# A report stream that starts and then never reports anything: the canary is never seen.
echo "Filtering the log data using the fake predicate"
exec sleep 3600
'''

# The real report stream with some of the sandbox's reports taken out, as a Mac that withholds
# reports leaves them out, so a case can set which report is lost (claude-config#5236) where this
# Mac alone decides what it withholds. FAKE_LOG_DROPS says which: "serve" for every report under
# serve's own tag, "beat" for the report of the monitor's second test connection. The kernel's
# connection lines, and every other report, pass as they came. The stream the monitor holds is
# `log` itself, which this becomes once it has started the filter its output goes through.
FAKE_LOG_DROPPING = r'''
import json, os, re, sys
drops = os.environ["FAKE_LOG_DROPS"]
r, w = os.pipe()
if os.fork() == 0:
    os.close(w)
    out = os.fdopen(1, "wb", buffering=0)
    for raw in os.fdopen(r, "rb"):
        try:
            message = json.loads(raw).get("eventMessage") or ""
        except (ValueError, AttributeError):
            message = ""
        if "Sandbox: " in message[:60]:
            tag = message.rsplit("\n", 1)[-1].strip()
            if drops == "serve" and re.match(r"^vg-egress-\d{8}T\d{6}Z-[0-9a-f]+-[0-9a-f]+$", tag):
                continue
            if drops == "beat" and tag.endswith("-beat") and re.search(r" remote:\S*?:20002\n", message):
                continue
        out.write(raw)
    os._exit(0)
os.close(r)
os.dup2(w, 1)
os.close(w)
os.execv("/usr/bin/log", ["log"] + sys.argv[1:])
'''


# The helper browser's executable file name, written out here and never read from egress.py: the
# cases below must fail if the rule is ever aimed at another name (L721).
BROWSER = "chrome-headless-shell"

# One connect per "<address>,<port>" argument (UDP) or "<address>,<port>,tcp", saying whether the
# kernel let it happen. A UDP connect sends no packet, so it reaches no host whatever address it
# names. A TCP one is started without waiting and closed at once, and is only ever aimed at 192.0.2.1,
# the reserved address the serve fixture of run_fixture.py already connects to, or at this machine
# on a port nothing listens on. A drive call appends its own arguments (open /invoices), which hold
# no comma and are passed over.
CONNECT_PL = r'''
use Socket qw(:all);
use Fcntl;
$| = 1;
for my $spec (grep { /,/ } @ARGV) {
  my ($host, $port, $tcp) = split /,/, $spec;
  my $v6 = $host =~ /:/;
  socket(my $s, $v6 ? PF_INET6 : PF_INET, $tcp ? SOCK_STREAM : SOCK_DGRAM, 0) or die "socket: $!";
  fcntl($s, F_SETFL, fcntl($s, F_GETFL, 0) | O_NONBLOCK) if $tcp;
  my $addr = $v6 ? pack_sockaddr_in6($port, inet_pton(AF_INET6, $host)) : pack_sockaddr_in($port, inet_aton($host));
  if (connect($s, $addr)) { print "$spec connected\n"; }
  elsif ($!{EINPROGRESS}) { print "$spec started\n"; }
  else { print "$spec failed: $!\n"; }
  close($s);
}
'''


# A program that holds a TCP connection to this machine on a port it is given by the system and, on
# the SAME port, makes a UDP connect to 198.51.100.1 (TEST-NET-2: reserved, and a UDP connect sends
# no packet) which it closes at once. It then goes on holding the first until the monitor has
# written its report for that port into the record, which the monitor does only after reading this
# process's sockets, or until 60 s have passed, and says which.
SAME_PORT_PL = r'''
use Socket qw(:all);
$| = 1;
socket(my $l, PF_INET, SOCK_STREAM, 0) or die "socket: $!";
bind($l, pack_sockaddr_in(0, INADDR_LOOPBACK)) or die "bind: $!";
listen($l, 1) or die "listen: $!";
my ($port) = unpack_sockaddr_in(getsockname($l));
socket(my $c, PF_INET, SOCK_STREAM, 0) or die "socket: $!";
connect($c, pack_sockaddr_in($port, INADDR_LOOPBACK)) or die "connect to this machine: $!";
socket(my $u, PF_INET, SOCK_DGRAM, 0) or die "socket: $!";
my $left = connect($u, pack_sockaddr_in($port, inet_aton("198.51.100.1"))) ? "connected" : "failed: $!";
close($u);
print "$port $left\n";
my $events = "$ENV{VERIFICATION_RECEIPT_DIR}/egress.jsonl";
my $seen = "never";
for (1 .. 1200) {
  if (open(my $f, "<", $events)) {
    local $/;
    my $text = <$f>;
    close($f);
    if ($text =~ /"event": "report"[^\n]*"port": $port,/) { $seen = "read"; last; }
  }
  select(undef, undef, undef, 0.05);
}
print "$seen\n";
'''


def stand_in_unavailable():
    """Why this machine cannot run a program whose executable FILE has a name of our choosing, or
    None when it can. The rule under test names the helper browser by its executable's file name, so
    the cases need a real executable called that (a copy of perl, which ships with macOS), not a
    script or a link: a script's process is its interpreter, and a link resolves to its target."""
    if NO_SANDBOX:
        return NO_SANDBOX
    if not os.access("/usr/bin/perl", os.X_OK):
        return "/usr/bin/perl is not on this Mac, so no stand in for the helper browser can be made"
    r = subprocess.run(["/usr/bin/perl", "-MSocket", "-e", "1"], capture_output=True, text=True)
    if r.returncode != 0:
        return "/usr/bin/perl cannot load Socket here (exit %d: %s)" % (r.returncode, r.stderr.strip()[:200])
    return None


NO_STAND_IN = stand_in_unavailable()
STAND_IN = unittest.skipIf(NO_STAND_IN, "UNMEASURED, not passed: %s" % NO_STAND_IN)

# Every headless browser this suite starts goes through headless-dom.sh, in the mode that becomes the
# browser by exec: the same process under the same executable file, which is what the refusal rule
# knows the helper browser by, started and stopped here. HEADLESS_DOM_CHROME names the browser.
HEADLESS_DOM = os.path.normpath(os.path.join(HERE, "..", "..", "design-rounds", "headless-dom.sh"))
BROWSER_COMMAND = ["/bin/bash", HEADLESS_DOM, "--headless", "--no-sandbox", "--disable-gpu", "--no-first-run",
                   "--disable-background-networking", "--disable-component-update", "--disable-sync",
                   "--proxy-server=http://127.0.0.1:9"]
_REAL_BROWSER = []


def browser_env(path, env=None):
    """The environment headless-dom.sh starts the browser at `path` from, in the browser's place."""
    return dict(os.environ if env is None else env, HEADLESS_DOM_CHROME=path, HEADLESS_DOM_EXEC="1")


def real_browser():
    """(path, None) for a real helper browser this suite can start, else (None, why not). Found where
    Playwright keeps it, then started once on about:blank, outside any sandbox and with a time
    limit: a blank page looks up no address, so that launch connects to nothing (L411)."""
    if _REAL_BROWSER:
        return _REAL_BROWSER[0]
    cache = os.environ.get("PLAYWRIGHT_BROWSERS_PATH") or os.path.expanduser("~/Library/Caches/ms-playwright")
    found = sorted(glob.glob(os.path.join(cache, "chromium_headless_shell-*", "chrome-headless-shell-*", BROWSER)))
    if NO_SANDBOX:
        answer = (None, NO_SANDBOX)
    elif not found:
        answer = (None, "no %s under %s, so there is no real helper browser to start" % (BROWSER, cache))
    elif not os.path.isfile(HEADLESS_DOM):
        answer = (None, "%s, which starts every headless browser, is not there" % HEADLESS_DOM)
    else:
        profile = tempfile.mkdtemp(prefix="vg-browser-check-")
        try:
            with children.started(BROWSER_COMMAND + ["--user-data-dir=" + profile, "--dump-dom", "about:blank"],
                                  stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                                  env=browser_env(found[-1])) as p:
                try:
                    out, err = p.communicate(timeout=60)
                    ok = p.returncode == 0 and "<html" in out
                    why = None if ok else "exit %s: %s" % (p.returncode, err.strip()[-200:])
                except subprocess.TimeoutExpired:
                    why = "still running after 60s"
        finally:
            shutil.rmtree(profile, ignore_errors=True)
        answer = (found[-1], None) if why is None else (None, "%s could not be started here (%s)" % (found[-1], why))
    _REAL_BROWSER.append(answer)
    return answer


class EgressTests(RunFixture):
    """The egress monitor (claude-config#1571): a run's receipt says what serve and the drive helper
    reached outside this machine, judged against areas.json's egress.allow, and the merge check in
    block mode passes only a clean verdict. The fixtures reach 127.0.0.1 and ::1, or 192.0.2.1,
    which is TEST-NET-1: reserved for documentation, so no real host is ever contacted."""

    def run_to_receipt(self, connect, drive_connect=None, wait_for=None, commands=None):
        self.extra_env = dict(self.extra_env, FAKE_CONNECT=connect)
        drive = None
        if drive_connect:
            drive = ('python3 -c "import socket; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM);'
                     ' s.connect((\'%s\', 9))"' % drive_connect)
        sha = self.commit(**dict({"drive": drive} if drive else {}, **(commands or {})))
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
        self.assertEqual(d.returncode, 0, d.stderr)
        if wait_for:
            self.wait_for_named(rid, wait_for)
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        return rid, sha, self.receipt(rid)

    def wait_for_named(self, rid, address):
        """Wait on the condition, the monitor naming the address, never a fixed time (L290).

        On a Mac that withholds sandbox reports (claude-config#3576) the address may never be named.
        There the wait ends on another condition the monitor's own log shows: a test connection it
        made has gone WITHHELD_AFTER_S with no report. The receipt then decides what the run read;
        nothing here waits for a reporting window to come round."""
        path = os.path.join(self.home, "receipts", rid, "egress.jsonl")
        deadline = time.monotonic() + 60
        unreported_since = {}
        while time.monotonic() < deadline:
            try:
                with open(path) as f:
                    text = f.read()
            except FileNotFoundError:
                text = ""
            if address in text:
                return
            made, reported = set(), set()
            for line in text.splitlines():
                try:
                    ev = json.loads(line)
                except ValueError:  # a line still being written
                    continue
                if ev.get("event") == "beat-fired":
                    made.add(ev["beat"])
                elif ev.get("event") == "beat":
                    reported.add(ev["beat"])
            now = time.monotonic()
            for beat in made - reported:
                unreported_since.setdefault(beat, now)
            if any(now - since >= WITHHELD_AFTER_S for beat, since in unreported_since.items() if beat not in reported):
                return
            time.sleep(0.05)
        self.fail("the monitor never named %s in %s, and its log shows no test connection unreported" % (address, path))

    def withheld(self, egress, drive_calls=1):
        """Whether this run's own receipt shows a report the monitor asked for that never arrived.
        That is the kind of Mac the run was on, read from the run itself and never assumed (L411)."""
        beats, canaries = egress["beats"], egress["canaries"]
        drives, others = egress["ledger"]["drive_beats"], egress["ledger"]["other_runs"]
        self.assertIsNone(beats["failure"], egress)
        self.assertEqual((egress["ledger"]["failure"], drives["failure"], others["failure"]), (None, None, None), egress)
        # One before the first canary, one each side of serve's start and one after serve was gone,
        # at the least; and one each side of every drive call, of which a run here makes one unless said.
        self.assertGreaterEqual(beats["fired"], 4, egress)
        self.assertEqual((drives["fired"], drives["unmade"], drives["unclosed"]), (2 * drive_calls, 0, 0), egress)
        self.assertGreaterEqual(egress["attach"]["seen"], 1, egress)
        # A canary is a round of three connections (claude-config#3319), and the receipt counts them
        # by connection: a whole number of rounds was fired, and no more were seen than fired.
        self.assertEqual(canaries["fired"], 3 * canaries["rounds"], egress)
        self.assertGreaterEqual(canaries["rounds"], 2, egress)  # the start canary and the end canary
        self.assertLessEqual(canaries["seen"], canaries["fired"], egress)
        self.assertEqual(sum(canaries["unseen"].values()), canaries["fired"] - canaries["seen"], egress)
        if (beats["reported"] < beats["fired"] or canaries["seen"] < canaries["fired"]
                or drives["reported"] < drives["fired"] or others["unreported"]):
            # Said in the test's own output, so a run of the suite shows which arm each test took.
            sys.stderr.write("[this Mac withheld %d of %d test connections, %d of %d canary connections %s, %d of"
                             " %d test connections around the drive call and %d of other runs'; the run read %s] "
                             % (beats["fired"] - beats["reported"], beats["fired"],
                                canaries["fired"] - canaries["seen"], canaries["fired"],
                                json.dumps(canaries["unseen"], sort_keys=True),
                                drives["fired"] - drives["reported"], drives["fired"], others["unreported"],
                                egress["verdict"]))
            return True
        return False

    def logged_only(self, egress):
        """(process, port) of every connection off this machine that the kernel's connection log
        showed beyond what the sandbox's reports named (claude-config#5236): its address is outside
        the allowed hosts or was never read."""
        return sorted({(k["process"], k["port"]) for k in egress["kernel"]["unreported"]
                       if k["outside"] or not k["addresses"]})

    def kernel_stood_in(self, egress):
        """Whether the kernel's connection log was whole for this run, read from the run itself and
        never assumed (L411): no line skipped, every test connection in it, every line tied to the
        run or ruled out. Said in the test's own output, beside which arm the run took."""
        kernel = egress["kernel"]
        whole = kernel["state"] == "measured"
        if whole:
            self.assertEqual((kernel["why"], kernel["skipped"], kernel["unparsed"], kernel["untied"]),
                             (None, {"udp": 0, "tcp": 0}, 0, []), egress)
            self.assertEqual(kernel["test_connections"]["logged"], kernel["test_connections"]["made"], egress)
            self.assertGreaterEqual(kernel["test_connections"]["made"], 4, egress)
        else:
            self.assertFalse(kernel["stood_in"], egress)
            self.assertTrue(kernel["why"], egress)
        sys.stderr.write("[the kernel's connection log was %s] " % ("whole" if whole else "not whole: %s" % kernel["why"]))
        return whole

    def assert_only_what_was_seen_on_a_mac_that_withheld(self, rid, sha, egress, made, refusable=()):
        """The withheld arm of a run whose fixture made connections off this machine: `made` is every
        (process, port) it made that leaves, each of them a TCP connect or a UDP connect, which the
        kernel's connection log shows too, and `refusable` the refused entries its drive call can
        produce. Some of their reports may never have been written, so the reports show a part of
        them and never anything else. Where the kernel's log was whole every one of them is in the
        receipt, by a report or by the log. Seeing any of them the run reads not-clean, with the
        gap said beside it; seeing none it reads unmeasured. Either way the merge is refused, and
        it is never clean."""
        seen, logged = set(self.left(egress)), self.logged_only(egress)
        self.assertLessEqual(seen, set(made), egress)
        # The kernel names a process by the start of its name where the name is long.
        for process, port in logged:
            self.assertTrue(any(port == p and name.startswith(process) for name, p in made), egress)
        self.assertLessEqual(set(self.refused(egress)), set(refusable), egress)
        if self.kernel_stood_in(egress):
            for name, port in made:
                self.assertTrue((name, port) in seen or any(port == p and name.startswith(process)
                                                            for process, p in logged), ((name, port), egress))
        if not seen and not logged:
            self.assertNotEqual(egress["kernel"]["state"], "measured", egress)
            return self.assert_unmeasured_because_reports_were_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn(WITHHELD, egress["why"])
        if logged:
            self.assertIn("the kernel's connection log shows connections by serve or the drive helper", egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])

    def assert_nothing_found_on_a_mac_that_withheld(self, rid, sha, egress, merge=True):
        """What a run that made no connection off this machine reads on a Mac that withheld a report
        (claude-config#5236). Where the kernel's connection log was whole it stands in for the
        reports that were lost, and the run is clean and says on whose word. Where it was not, the
        run is unmeasured as it always was, and says why the log could not stand in. With merge
        False the merge check is left to the caller, for a run refused at merge whatever its egress."""
        self.assertEqual(self.logged_only(egress), [], egress)
        if not self.kernel_stood_in(egress):
            self.assertIn("kernel's connection log could not stand in", egress["why"])
            return self.assert_unmeasured_because_reports_were_withheld(rid, sha, egress, merge)
        if egress["verdict"] != "clean":
            # Something other than a lost report was short, which no other log makes up for.
            drives = egress["ledger"]["drive_beats"]
            self.assertTrue(drives["unmade"] or drives["unclosed"] or egress["ledger"]["other_runs"]["failure"], egress)
            return self.assert_unmeasured_because_reports_were_withheld(rid, sha, egress, merge)
        self.assertTrue(egress["kernel"]["stood_in"], egress)
        self.assertIn(WITHHELD, egress["why"])
        self.assertIn("kernel's own connection log stood in", egress["why"])
        self.assertIn("UDP datagram sent without connecting", egress["why"])
        self.assertIsNotNone(egress["measured_to"])
        if not merge:
            return
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    def assert_unmeasured_because_reports_were_withheld(self, rid, sha, egress, merge=True):
        """What a run reads on a Mac that withheld a report, where the kernel's connection log could
        not stand in for it: unmeasured, saying so, and no merge."""
        self.assertEqual(egress["verdict"], "unmeasured", egress)
        self.assertFalse(egress["kernel"]["stood_in"], egress)
        self.assertIn(WITHHELD, egress["why"])
        self.assertIn("cannot be trusted", egress["why"])
        self.assertIsNone(egress["measured_to"])
        if not merge:
            return
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-unmeasured"])
        self.assertIn(WITHHELD, out["text"])

    def assert_no_beat_program_left(self, rid):
        beat_program = self.beat_program(rid)
        self.assertFalse(os.path.exists(beat_program), "the beat program's copy was left in the run's own folder")
        self.assertEqual(wait_not_running(beat_program), [], "the beat program outlived the run")

    def a_probe_in(self, folder):
        """A file this test puts in the ledger's folder, which real runs read, under a name no run's
        file has: what a test tries there touches that one file and nothing else."""
        os.makedirs(folder, mode=0o700, exist_ok=True)
        probe = os.path.join(folder, "write-probe-%d-%s" % (os.getpid(), os.urandom(4).hex()))
        with open(probe, "w") as f:
            f.write("kept\n")

        def cleared():
            for path in (probe, probe + ".new"):
                with contextlib.suppress(FileNotFoundError):
                    os.unlink(path)
            with contextlib.suppress(FileNotFoundError):
                os.rmdir(probe + ".d")
        self.addCleanup(cleared)
        return probe

    @MEASURED
    def test_nothing_serve_or_a_drive_call_writes_changes_what_the_next_drive_call_runs_or_runs_under(self):
        # Serve puts its own program and profile beside the receipt under the names of the run's,
        # tries every way to change the run's where they are kept, and aims the harness's next
        # write of the receipt at the run's word through a symlink. Its drive helper tries to write
        # in the ledger's folder, and on its second call rewrites the receipt to name no sandbox.
        # A third drive call follows.
        folder = self.ledgers()
        probe = self.a_probe_in(folder)
        for name, text in (("forge.py", FORGE), ("swap.py", SWAP), ("unwrap.py", UNWRAP)):
            with open(os.path.join(self.fake, name), "w") as f:
                f.write(text)
        sha = self.commit(
            serve='python3 "$FAKE_DIR/swap.py" "%s" %s > "$FAKE_DIR/serve-out" 2>&1; '
                  % (folder, " ".join(FORGE_A_RUNS_FILE)) + SERVE,
            drive='python3 "$FAKE_DIR/unwrap.py" "%s" %s; sh scripts/drive.sh' % (probe, " ".join(FORGE_ONE_FILE)))
        self.extra_env = dict(self.extra_env, FAKE_CONNECT="local")
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        rdir, run = os.path.join(self.home, "receipts", rid), os.path.join(folder, rid + ".run")
        for _ in range(2):
            d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
            self.assertEqual(d.returncode, 0, d.stderr)
        kept = ("egress-beat", "egress-drive.sb", "drive.json")
        modes = {name: os.stat(os.path.join(run, name)).st_mode & 0o777 for name in kept if os.path.exists(os.path.join(run, name))}
        after = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
        s = self.run_cli("stop", rid)
        rec = self.receipt(rid)
        # Each claim is said on its own, since one run pays for them all.
        with self.subTest("the harness wrote nothing through the symlink serve left where the receipt is written"):
            self.assertEqual(modes, {"egress-beat": 0o500, "egress-drive.sb": 0o400, "drive.json": 0o400},
                             "what a drive call runs and runs under is open to a write by the harness")
            self.assertFalse(os.path.islink(os.path.join(rdir, "receipt.json")), "the receipt is the symlink serve left")
            # The three keys the helper added (sandbox, ledger, egress_ledger) are the served app's
            # to name, so the refusal counts them.
            self.assertIn("holds 3 keys the record does not have", rec["receipt_refused"][0]["how"],
                          "the drive helper's word was never in the receipt")
            self.assertNotIn("ledger", rec, "the receipt was not written again from the run's own record")
            self.assertFalse(os.path.exists(os.path.join(self.fake, "serves-own-ledger.jsonl")),
                             "a drive call wrote its test connections to the ledger serve named")
        with self.subTest("every test connection beside a drive call was made by the run's own beat program"):
            with open(os.path.join(folder, rid + ".jsonl")) as f:
                lines = [json.loads(line) for line in f]
            pids = [e["pid"] for e in lines if e["e"] == "pid" and e["k"].startswith("drive-")]
            self.assertNotIn(int(self.said("forged-pid")[0]), pids, "the pid serve's program says is in the ledger")
            self.assertEqual(len(pids), 4, lines)
        with self.subTest("a drive call writes nothing in the ledger's folder, and none is run once the receipt was rewritten"):
            self.assertEqual((after.returncode, s.returncode), (4, 4), after.stderr + s.stderr)
            self.assertIn("receipt-disagrees", after.stderr)
            self.assertIn("receipt-disagrees", s.stderr)
            self.assertEqual(self.said("drive-calls"), ["ran", "ran"], "the drive helper ran for a receipt that was rewritten")
            self.assertTrue(rec["egress_sandbox"] and rec["egress_drive_sandbox"],
                            "the receipt was not written again from the run's own record")
            self.assertEqual(self.said("drive-out"), ["%s EPERM" % way for way in FORGE_ONE_FILE])
            with open(probe) as f:
                self.assertEqual(f.read(), "kept\n")
        with self.subTest("nothing serve tried changed what the harness trusts, in the run's own folder"):
            self.assertEqual(self.said("serve-out"), ["%s %s EPERM" % (name, way)
                                                      for name in ("egress-beat", "egress-drive.sb", "drive.json")
                                                      for way in FORGE_A_RUNS_FILE])
            # Each still holds what the monitor wrote, worked out here and not read back from the run.
            self.assertEqual([n for n in os.listdir(run) if n.endswith((".new", ".d", ".s", ".moved"))], [])
            with open(os.path.join(run, "egress-drive.sb")) as f, mock.patch.dict(os.environ, VERIFICATION_HOME=self.home):
                self.assertEqual(f.read(), egress.drive_profile_text("vg-egress-" + rid, folder))
            with open(os.path.join(run, "drive.json")) as f:
                self.assertEqual(json.load(f), {"sandbox": ["/usr/bin/sandbox-exec", "-f", os.path.join(run, "egress-drive.sb")],
                                                "ledger": os.path.join(folder, rid + ".jsonl")})
        with self.subTest("the receipt folder is still serve's and the drive helper's to write in"):
            self.assertTrue(os.path.exists(os.path.join(rdir, "egress-beat")), "serve's own program beside the receipt")
            self.assertTrue(os.path.exists(os.path.join(rdir, "shot.png")), "the drive helper's own file beside the receipt")
        self.assert_no_beat_program_left(rid)
        with self.subTest("a run whose receipt was rewritten is refused at merge, whatever its egress read"):
            out = self.merge_verdict(rid, sha)
            self.assertEqual((out["decision"], sorted({p["kind"] for p in out["problems"]})),
                             ("refuse", ["receipt-disagrees"]), out)
        egress_field = rec["egress"]
        if self.withheld(egress_field, drive_calls=2):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress_field, merge=False)
        self.assertEqual(egress_field["verdict"], "clean", egress_field)

    def assert_the_real_beat_program_ended_well(self, rid):
        """The real ad hoc signed copy of bash, under the real sandbox, ran until its input closed
        and exited 0, and the monitor read that. A bad ending makes a run unmeasured, so this is what
        shows the rule does not fire on the program as it really is (L147)."""
        with open(os.path.join(self.home, "receipts", rid, "egress.jsonl")) as f:
            events = [json.loads(line) for line in f]
        ended = [(e["exit"], e["early"], e["killed"]) for e in events if e["event"] == "beat-ended"]
        self.assertEqual(ended, [(0, False, False)], events)

    def merge_verdict(self, rid, sha):
        """The merge check's judgment in block mode, over this run's real receipt, through the same
        readers the hook uses (verification.py)."""
        import merge_check as mc
        import test_merge_check as tmc
        f = tmc.Fixture(tempfile.mkdtemp(dir=self.tmp.name))
        f.home = self.home
        f.view["headRefOid"] = sha
        f.pin = "required " + sha
        f.comments = [tmc.comment(tmc.record(sha=sha, rid=rid))]
        f.save()
        out = mc.verdict(f.dir, home=self.home)
        self.assertEqual(out["mode"], "block")
        return out

    # The four runs below go through the real sandbox, and what each must read depends on the Mac
    # (claude-config#3576). Where every report the monitor asked for arrived, the run reads as it
    # always did. Where one did not, a run in which nothing outside was SEEN reads unmeasured,
    # never clean, and a run in which something outside was seen still reads not-clean. Which Mac
    # this is comes from the run's own receipt, and each arm asserts in full: nothing is retried
    # until a reporting window has gone.

    @MEASURED
    def test_a_serve_that_reaches_only_this_machine_is_clean(self):
        rid, sha, rec = self.run_to_receipt("local")
        egress = rec["egress"]
        self.assertEqual(egress["destinations"], [], egress)
        self.assertEqual(egress["allowed_hosts"], ["127.0.0.1", "localhost", "::1"])
        self.assert_no_beat_program_left(rid)
        self.assert_the_real_beat_program_ended_well(rid)
        if self.withheld(egress):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertFalse(egress["kernel"]["stood_in"], egress)
        self.assertIn("no connection", egress["why"])
        self.assertEqual(egress["beats"]["unreported"], [], egress)
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    @MEASURED
    def test_nothing_serve_or_a_drive_call_runs_can_write_in_the_ledgers_folder_and_the_run_still_does(self):
        # The folder is the one the run itself writes, which real runs read: what is tried here
        # touches one file this test puts there, under a name no run's file has, and nothing else.
        folder = self.ledgers()
        probe = self.a_probe_in(folder)
        with open(os.path.join(self.fake, "forge.py"), "w") as f:
            f.write(FORGE)
        os.makedirs(os.path.join(self.fake, "serve-wrote"))
        os.makedirs(os.path.join(self.fake, "drive-wrote"))
        forge = 'python3 "$FAKE_DIR/forge.py" "%s" "$FAKE_DIR/%%s-wrote" %s > "$FAKE_DIR/%%s-out"' % (
            probe, " ".join(FORGE_ONE_FILE))
        rid, sha, rec = self.run_to_receipt("local", commands={
            "serve": forge % ("serve", "serve") + "; " + SERVE,
            "drive": forge % ("drive", "drive") + "; sh scripts/drive.sh"})
        refused = ["%s EPERM" % way for way in FORGE_ONE_FILE]
        self.assertEqual((self.said("serve-out"), self.said("drive-out")), (refused, refused))
        with open(probe) as f:
            self.assertEqual(f.read(), "kept\n")
        self.assertEqual([n for n in os.listdir(folder) if n.startswith(os.path.basename(probe))], [os.path.basename(probe)])
        # The monitor and the drive harness run under no profile, and their lines are all there.
        egress = rec["egress"]
        with open(os.path.join(folder, rid + ".jsonl")) as f:
            keys = [json.loads(line)["k"] for line in f]
        for side in ("-before", "-after"):
            self.assertTrue([k for k in keys if k.startswith("drive-") and k.endswith(side)], (side, keys))
        self.assertGreaterEqual(len([k for k in keys if k.startswith("beat-")]), 4, keys)
        if self.withheld(egress):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)

    @MEASURED
    def test_a_serve_that_reaches_an_outside_host_is_not_clean_and_names_it(self):
        rid, sha, rec = self.run_to_receipt("outside", wait_for="192.0.2.1")
        egress = rec["egress"]
        named = [d for d in egress["destinations"] if d["address"] == "192.0.2.1"]
        if not named:
            # Only a Mac that withheld reports may fail to name it by a report, and then the run is
            # never clean: the kernel's connection log names it where that was whole.
            self.assertTrue(self.withheld(egress), egress)
            self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, [("Python", 9)])
            if egress["kernel"]["state"] == "measured":
                # Or no address, where the connection closed before lsof could name it.
                outside = [k["outside"] for k in egress["kernel"]["unreported"]]
                if outside == [[]]:
                    self.assertIn("Python port 9 (TCP): closed before it could be read", egress["why"])
                else:
                    self.assertEqual(outside, [["192.0.2.1"]], egress)
                    self.assertIn("192.0.2.1 port 9", egress["why"])
                    self.assertIn("192.0.2.1", self.merge_verdict(rid, sha)["text"])
            return
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("192.0.2.1", egress["why"])
        self.assertEqual(len(named), 1, egress)
        self.assertEqual((named[0]["port"], named[0]["allowed"]), (9, False))
        self.assertGreaterEqual(named[0]["reports"], 1)
        if self.withheld(egress):  # what was seen is never downgraded, and the gap is said beside it
            self.assertIn(WITHHELD, egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])
        self.assertIn("192.0.2.1", out["text"])

    @MEASURED
    def test_an_allowed_outside_host_is_clean(self):
        self.doc_over = {"egress": {"allow": ["192.0.2.1"]}}
        rid, sha, rec = self.run_to_receipt("outside", wait_for="192.0.2.1")
        egress = rec["egress"]
        if self.withheld(egress):
            self.assertEqual([d for d in egress["destinations"] if not d["allowed"]], [], egress)
            self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
            if egress["verdict"] == "clean" and not egress["destinations"]:
                # The report of the one connection was lost, and the kernel's log shows where it went.
                self.assertEqual([(k["addresses"], k["outside"]) for k in egress["kernel"]["unreported"]],
                                 [(["192.0.2.1"], [])], egress)
                self.assertIn("192.0.2.1 port 9 (192.0.2.1)", egress["why"])
            return
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertEqual([(d["address"], d["allowed"]) for d in egress["destinations"]], [("192.0.2.1", True)])

    @MEASURED
    def test_the_drive_helper_is_measured_too(self):
        rid, sha, rec = self.run_to_receipt("local", drive_connect="192.0.2.2")
        egress = rec["egress"]
        if not egress["unnamed"] and not egress["destinations"]:
            # The drive helper's connection was never reported. Main read this run clean (the
            # failure #3576 was filed for); only a Mac that withheld may do it, and then the run is
            # not clean by the kernel's connection log where that was whole, and unmeasured where not.
            self.assertTrue(self.withheld(egress), egress)
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, [("Python", 9)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("port 9", egress["why"])
        if self.withheld(egress):  # what was seen is never downgraded, and the gap is said beside it
            self.assertIn(WITHHELD, egress["why"])

    # The kernel's own connection log (claude-config#5236), read by the same stream. Whether it was
    # whole for a run depends on what else this Mac did meanwhile, so each case reads that from the
    # run's own receipt and says UNMEASURED where it was not (L411).

    @MEASURED
    def test_the_kernels_connection_log_is_read_for_the_whole_run_and_shows_every_test_connection(self):
        rid, sha, rec = self.run_to_receipt("local")
        kernel = rec["egress"]["kernel"]
        if kernel["state"] != "measured":
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not whole for this run: %s"
                          % kernel["why"])
        made = rec["egress"]["beats"]["fired"]
        self.assertGreaterEqual(made, 4, kernel)
        self.assertEqual(kernel["test_connections"], {"made": made, "logged": made}, kernel)
        self.assertEqual((kernel["skipped"], kernel["unparsed"], kernel["untied"], kernel["unreported"]),
                         ({"udp": 0, "tcp": 0}, 0, [], []), kernel)
        # Serve's connections to this machine are in no line of it, and nothing was written for one.
        # A line is written into the record before it is known whose it is, so the monitor's own
        # short programs may be there, each of which says its pid only once it has ended.
        written = self.events(rid, "kernel")
        self.assertEqual([e for e in written if e["whose"] == "run"], [], written)

    @MEASURED
    def test_a_connection_by_serve_is_in_the_kernels_connection_log_and_tied_to_the_run(self):
        # Whatever this Mac did with the sandbox's report of it.
        rid, sha, rec = self.run_to_receipt("outside", wait_for="192.0.2.1")
        egress = rec["egress"]
        if not egress["kernel"]["test_connections"]["logged"]:
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not read in this run: %s"
                          % egress["kernel"]["why"])
        # The kernel's log hides addresses, so a line is named by asking lsof about its socket once
        # the line is read. Under load the connection can close first: the line then has no address,
        # and the run must say so and still read not clean.
        logged = [(e["protocol"], e["addresses"], e["name_error"]) for e in self.events(rid, "kernel")
                  if (e["whose"], e["process"], e["port"]) == ("run", "Python", 9)]
        tcp = [e for e in logged if e[0] == "tcp"]
        self.assertTrue(tcp, self.events(rid, "kernel"))
        self.assertEqual(egress["verdict"], "not-clean", egress)
        for protocol, addresses, name_error in tcp:
            if addresses:
                self.assertEqual(addresses, ["192.0.2.1"], logged)
                self.assertIn("192.0.2.1 port 9", egress["why"])
            else:
                self.assertIsNone(name_error, logged)
                self.assertIn("Python port 9 (TCP): closed before it could be read", egress["why"])

    def with_reports_dropped(self, which):
        """Have the monitor read the real stream with the sandbox's reports of `which` taken out."""
        fake_log = os.path.join(self.fake, "log")
        with open(fake_log, "w") as f:
            f.write("#!%s -I\n%s" % (sys.executable, FAKE_LOG_DROPPING))
        os.chmod(fake_log, 0o755)
        self.extra_env = dict(self.extra_env, VERIFICATION_EGRESS_LOG=fake_log, FAKE_LOG_DROPS=which)

    @MEASURED
    def test_a_connection_whose_sandbox_report_never_arrived_is_found_in_the_kernels_connection_log(self):
        # Every report but serve's arrives, so only the kernel's log can show serve's connection.
        self.with_reports_dropped("serve")
        rid, sha, rec = self.run_to_receipt("outside", wait_for="192.0.2.1")
        egress = rec["egress"]
        self.assertEqual((egress["destinations"], egress["unnamed"]), ([], []), egress)
        if not egress["kernel"]["test_connections"]["logged"]:
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not read in this run: %s"
                          % egress["kernel"]["why"])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        found = [(k["process"], k["port"], k["protocol"], k["outside"]) for k in egress["kernel"]["unreported"]]
        # As above, the connection may have closed before lsof could name it; then the line has no
        # address, and the run still reads not clean and says why.
        named = found == [("Python", 9, "tcp", ["192.0.2.1"])]
        if named:
            self.assertIn("outside egress.allow that no sandbox report named", egress["why"])
            self.assertIn("192.0.2.1 port 9 (Python)", egress["why"])
        else:
            self.assertEqual(found, [("Python", 9, "tcp", [])], egress)
            self.assertIn("Python port 9 (TCP): closed before it could be read", egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])
        if named:
            self.assertIn("192.0.2.1", out["text"])

    @MEASURED
    def test_a_run_with_a_lost_report_and_a_whole_kernel_log_reads_clean_and_says_on_whose_word(self):
        self.with_reports_dropped("beat")
        rid, sha, rec = self.run_to_receipt("local")
        egress = rec["egress"]
        self.assertGreaterEqual(egress["beats"]["fired"] - egress["beats"]["reported"], 1, egress)
        self.assertTrue(self.withheld(egress), egress)
        self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        if egress["kernel"]["state"] != "measured":
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not whole for this run: %s"
                          % egress["kernel"]["why"])
        self.assertEqual(egress["verdict"], "clean", egress)

    @MEASURED
    def test_a_drive_helpers_connection_whose_sandbox_report_never_arrived_is_found_in_the_kernels_log(self):
        # The helper's program connects and is gone at once: it is tied to the run by the harness
        # that started it, whose pid the ledger holds. A drive call's reports carry serve's tag.
        self.with_reports_dropped("serve")
        rid, sha, rec = self.run_to_receipt("local", drive_connect="192.0.2.2")
        egress = rec["egress"]
        self.assertEqual((egress["destinations"], egress["unnamed"]), ([], []), egress)
        if egress["kernel"]["state"] != "measured":
            self.skipTest("UNMEASURED, not passed: the kernel's connection log was not whole for this run: %s"
                          % egress["kernel"]["why"])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual([(k["process"], k["port"], k["protocol"]) for k in egress["kernel"]["unreported"]],
                         [("Python", 9, "udp")], egress)

    # The one refusal (claude-config#3319).
    # The helper browser a drive call starts asks, before its first address lookup, whether a fixed
    # public IPv6 address could be reached: a UDP connect to port 443 that sends nothing and that the
    # monitor could never name, so every run with a browser was not clean. The drive profile refuses
    # that one kind of connection for that one executable, and each refusal is written into the record.
    # 198.51.100.1 is TEST-NET-2 and 192.0.2.1 TEST-NET-1: reserved, so no real host is contacted.
    #
    # These runs go through the real sandbox too, so they read by the same rule as the four above
    # (claude-config#3576): what the kernel DID to a connection (the program's own words, in
    # drive-out) is asserted on every Mac, since no report is needed for it. What the run READ is
    # asserted in full where every report the monitor asked for arrived, and on a Mac whose receipt
    # shows one withheld it is unmeasured, or not-clean for whatever was seen, and never clean.

    def named_program(self, name):
        """A real executable whose file is called `name` (a copy of perl), and the script it runs."""
        bindir = os.path.join(self.fake, "bin")
        os.makedirs(bindir, exist_ok=True)
        path = os.path.join(bindir, name)
        shutil.copy("/usr/bin/perl", path)
        r = subprocess.run([path, "-MSocket", "-e", "1"], capture_output=True, text=True)
        if r.returncode != 0:
            self.skipTest("UNMEASURED, not passed: a copy of perl named %s does not run here (exit %d: %s)"
                          % (name, r.returncode, r.stderr.strip()[:200]))
        with open(os.path.join(self.fake, "connect.pl"), "w") as f:
            f.write(CONNECT_PL)

    def udp(self, program, *specs, out="drive-out"):
        """The shell words that have `program` try one UDP connect per "<address>,<port>"."""
        return '"$FAKE_DIR/bin/%s" "$FAKE_DIR/connect.pl" %s > "$FAKE_DIR/%s"' % (program, " ".join(specs), out)

    def said(self, name="drive-out"):
        with open(os.path.join(self.fake, name)) as f:
            return f.read().splitlines()

    def events(self, rid, *kinds):
        with open(os.path.join(self.home, "receipts", rid, "egress.jsonl")) as f:
            return [e for e in map(json.loads, f) if e.get("event") in kinds]

    def left(self, egress):
        """(process, port) of every connection the receipt says left this machine, named or not."""
        return sorted([(u["process"], u["port"]) for u in egress["unnamed"]]
                      + [(p, d["port"]) for d in egress["destinations"] for p in d["processes"]])

    def refused(self, egress):
        return [(r["process"], r["port"], r["by_the_rule"]) for r in egress["refused"]]

    @STAND_IN
    def test_the_helper_browsers_udp_443_is_refused_and_recorded_and_the_run_is_clean(self):
        self.named_program(BROWSER)
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": self.udp(BROWSER, "198.51.100.1,443")})
        self.assertEqual(self.said(), ["198.51.100.1,443 failed: Operation not permitted"])
        egress = rec["egress"]
        self.assertEqual((egress["destinations"], egress["unnamed"]), ([], []), egress)
        if self.withheld(egress):
            self.assertIn(self.refused(egress), ([], [(BROWSER, 443, True)]), egress)
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertEqual(self.refused(egress), [(BROWSER, 443, True)])
        self.assertGreaterEqual(egress["refused"][0]["reports"], 1)
        self.assertIn("refused", egress["why"])
        written = self.events(rid, "refused", "report")
        self.assertEqual([(e["event"], e["process"], e["port"]) for e in written], [("refused", BROWSER, 443)])
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    def reported(self, rid):
        """(process, port) of every connection the record says left this machine. Never a count: the
        kernel collapses repeats of one line, so a count is a lower bound."""
        return sorted({(e["process"], e["port"]) for e in self.events(rid, "report")})

    @STAND_IN
    def test_the_helper_browser_on_every_other_route_is_still_reported_and_not_clean(self):
        # The control: the same executable, off this machine, on every route but the refused one.
        # UDP one port over, UDP on another port, and TCP to port 443 itself, which is where a page
        # lands when HTTP/3 is refused. Each is let through and reported, the run is not clean, and
        # the refusal beside them is counted apart.
        self.named_program(BROWSER)
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": self.udp(
            BROWSER, "198.51.100.1,443", "198.51.100.1,9", "198.51.100.1,8443", "192.0.2.1,443,tcp")})
        self.assertEqual(self.said(), ["198.51.100.1,443 failed: Operation not permitted", "198.51.100.1,9 connected",
                                       "198.51.100.1,8443 connected", "192.0.2.1,443,tcp started"])
        egress = rec["egress"]
        if self.withheld(egress):
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(
                rid, sha, egress, [(BROWSER, 9), (BROWSER, 443), (BROWSER, 8443)], [(BROWSER, 443, True)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual(sorted(set(self.left(egress))), [(BROWSER, 9), (BROWSER, 443), (BROWSER, 8443)])
        self.assertEqual(self.refused(egress), [(BROWSER, 443, True)])
        self.assertEqual(self.reported(rid), [(BROWSER, 9), (BROWSER, 443), (BROWSER, 8443)])
        self.assertEqual([(e["process"], e["port"]) for e in self.events(rid, "refused")], [(BROWSER, 443)])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])

    @STAND_IN
    def test_another_program_in_a_drive_call_is_not_refused_and_is_reported_as_before(self):
        # Every route, the refused one included: under the profile of drive calls a program that is
        # not the helper browser is refused nothing, and nothing it does goes unreported. With one
        # line fewer in that profile its UDP connect to port 443 passed in silence (macOS 26.6.2).
        # Two programs, so the two connections to port 443 are two lines no count could merge.
        self.named_program("other-program")
        self.named_program("other-by-tcp")
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "%s; %s" % (
            self.udp("other-program", "198.51.100.1,443", "198.51.100.1,9"),
            self.udp("other-by-tcp", "192.0.2.1,443,tcp", out="drive-out-tcp"))})
        self.assertEqual(self.said(), ["198.51.100.1,443 connected", "198.51.100.1,9 connected"])
        self.assertEqual(self.said("drive-out-tcp"), ["192.0.2.1,443,tcp started"])
        egress = rec["egress"]
        everything = [("other-by-tcp", 443), ("other-program", 9), ("other-program", 443)]
        self.assertEqual(self.events(rid, "refused"), [])
        if self.withheld(egress):
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, everything)
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual(sorted(set(self.left(egress))), everything)
        self.assertEqual(self.reported(rid), everything)
        self.assertEqual(egress["refused"], [])
        self.assertEqual(self.events(rid, "refused"), [])

    @STAND_IN
    def test_the_served_app_running_the_same_executable_is_not_refused(self):
        # The rule is in the drive profile only. Serve's tree runs an executable with the browser's
        # name, makes the same connection, and it is allowed and reported as it always was.
        self.named_program(BROWSER)
        serve = self.udp(BROWSER, "198.51.100.1,443", out="serve-out") + "; " + SERVE
        rid, sha, rec = self.run_to_receipt("local", commands={"serve": serve})
        self.assertEqual(self.said("serve-out"), ["198.51.100.1,443 connected"])
        egress = rec["egress"]
        self.assertEqual(egress["refused"], [])
        if self.withheld(egress):
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, [(BROWSER, 443)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual(self.left(egress), [(BROWSER, 443)])

    @STAND_IN
    def test_udp_to_port_443_on_this_machine_is_not_refused(self):
        self.named_program(BROWSER)
        rid, sha, rec = self.run_to_receipt(
            "local", commands={"drive": self.udp(BROWSER, "127.0.0.1,443", "::1,443")})
        self.assertEqual(self.said(), ["127.0.0.1,443 connected", "::1,443 connected"])
        egress = rec["egress"]
        self.assertEqual((egress["refused"], egress["destinations"], egress["unnamed"]), ([], [], []))
        if self.withheld(egress):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)

    # Connections to this machine by a drive call, on ports nothing listens on and no connection off
    # this machine in these cases uses: TCP and UDP, IPv4 and IPv6.
    TO_THIS_MACHINE = ("127.0.0.1,7,tcp", "::1,7,tcp", "127.0.0.1,11", "::1,11")
    THIS_MACHINE_PORTS = (7, 11)

    def assert_let_through_to_this_machine(self, said):
        """Every connect to this machine in `said` was let through: the kernel answers a TCP connect
        to a port nothing listens on with a refusal of the connection or lets it start, and
        refuses none of them for the sandbox."""
        local = [line for line in said if line.startswith(("127.0.0.1,", "::1,"))]
        self.assertEqual([line.split(" ", 1)[0] for line in local], list(self.TO_THIS_MACHINE), said)
        self.assertEqual([line for line in local if "Operation not permitted" in line], [], said)

    @STAND_IN
    def test_a_drive_call_that_reaches_only_this_machine_by_tcp_and_udp_is_clean(self):
        # A drive helper that opens a page served on this machine connects to it by TCP. A profile
        # whose last rules are the refusal's two lines makes macOS 27.2 report every such
        # connection, by the helper browser's name and by any other, so the run is never clean
        # (claude-config#3700). The last line of the profile of drive calls is what this holds.
        self.named_program(BROWSER)
        self.named_program("other-program")
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "%s; %s" % (
            self.udp(BROWSER, *self.TO_THIS_MACHINE),
            self.udp("other-program", *self.TO_THIS_MACHINE, out="drive-out-other"))})
        self.assert_let_through_to_this_machine(self.said())
        self.assert_let_through_to_this_machine(self.said("drive-out-other"))
        egress = rec["egress"]
        self.assertEqual(self.events(rid, "report", "refused"), [], egress)
        self.assertEqual((egress["refused"], egress["destinations"], egress["unnamed"]), ([], [], []), egress)
        if self.withheld(egress):
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    @STAND_IN
    def test_a_drive_call_is_left_alone_on_this_machine_and_still_reported_and_refused_off_it(self):
        # Both halves of the last line of the profile of drive calls, in one drive call, by the
        # helper browser's name and by another program. To this machine: let through, with no
        # report and no refusal written. Off this machine, on ports of their own: each still
        # reported, the helper browser's UDP connect to port 443 still refused and recorded, and
        # the run not clean. So the line that leaves this machine alone hides nothing that leaves.
        self.named_program(BROWSER)
        self.named_program("other-program")
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "%s; %s" % (
            self.udp(BROWSER, *(self.TO_THIS_MACHINE + ("198.51.100.1,443", "198.51.100.1,9", "192.0.2.1,8443,tcp"))),
            self.udp("other-program", *(self.TO_THIS_MACHINE + ("198.51.100.1,443", "198.51.100.1,8443")),
                     out="drive-out-other"))})
        said, other = self.said(), self.said("drive-out-other")
        self.assert_let_through_to_this_machine(said)
        self.assert_let_through_to_this_machine(other)
        self.assertEqual(said[len(self.TO_THIS_MACHINE):], ["198.51.100.1,443 failed: Operation not permitted",
                                                           "198.51.100.1,9 connected", "192.0.2.1,8443,tcp started"])
        self.assertEqual(other[len(self.TO_THIS_MACHINE):], ["198.51.100.1,443 connected", "198.51.100.1,8443 connected"])
        egress = rec["egress"]
        # Nothing was written for a connection to this machine, as a report or as a refusal.
        written = self.events(rid, "report", "refused")
        self.assertEqual([e for e in written if e["port"] in self.THIS_MACHINE_PORTS], [], written)
        self.assertEqual([u for u in egress["unnamed"] if u["port"] in self.THIS_MACHINE_PORTS], [], egress)
        self.assertNotEqual(egress["verdict"], "clean", egress)
        everything = [(BROWSER, 9), (BROWSER, 8443), ("other-program", 443), ("other-program", 8443)]
        if self.withheld(egress):
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, everything,
                                                                         [(BROWSER, 443, True)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual(sorted(set(self.left(egress))), everything)
        self.assertEqual(self.reported(rid), everything)
        self.assertEqual(self.refused(egress), [(BROWSER, 443, True)])
        self.assertEqual([(e["process"], e["port"]) for e in self.events(rid, "refused")], [(BROWSER, 443)])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])

    @STAND_IN
    def test_a_connection_that_closed_is_not_excused_by_one_to_this_machine_on_the_same_port(self):
        # Why a report is never read as local from what lsof shows (pull request 3570). One program
        # holds a TCP connection to this machine on a port and, on the same port, makes a UDP connect
        # off this machine that has closed before lsof runs. The report names the process and the
        # port, and all lsof can show for them is the connection to this machine. No connection to
        # this machine is reported (the last line of the profile of drive calls sees to that where
        # macOS 27.2 would report one), so the report is the one that left. The run is not clean,
        # and the record says what was seen.
        self.named_program("other-program")
        with open(os.path.join(self.fake, "same-port.pl"), "w") as f:
            f.write(SAME_PORT_PL)
        rid, sha, rec = self.run_to_receipt("local", commands={
            "drive": '"$FAKE_DIR/bin/other-program" "$FAKE_DIR/same-port.pl" > "$FAKE_DIR/drive-out"'})
        said = self.said()
        self.assertEqual(len(said), 2, said)
        port, left = said[0].split(" ", 1)
        port = int(port)
        self.assertEqual(left, "connected")
        egress = rec["egress"]
        self.assertNotEqual(egress["verdict"], "clean", egress)
        self.assertEqual((egress["destinations"], egress["refused"]), ([], []), egress)
        if said[1] != "read":
            # The report never reached the record, which only a Mac that withheld it may do.
            self.assertTrue(self.withheld(egress), egress)
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(rid, sha, egress, [("other-program", port)])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual([(u["process"], u["port"], u["name_error"], u["this_machine"]) for u in egress["unnamed"]],
                         [("other-program", port, None, ["127.0.0.1"])], egress)
        self.assertIn("other-program port %d" % port, egress["why"])
        self.assertIn("was to this machine (127.0.0.1)", egress["why"])
        # The REPORT is never said to be for a connection that closed. The kernel's own line for
        # the UDP connect may be there too, and that one did close before it could be read.
        self.assertNotRegex(egress["why"], r"\(\d+ reports?\): closed before it could be read")
        seen = self.events(rid, "report")
        self.assertEqual({(e["process"], e["port"], tuple(e["addresses"]), tuple(e["this_machine"])) for e in seen},
                         {("other-program", port, (), ("127.0.0.1",))}, seen)
        if self.withheld(egress):  # what was seen is never downgraded, and the gap is said beside it
            self.assertIn(WITHHELD, egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])

    def with_a_real_browser(self, goes=None):
        path, why = real_browser()
        if not path:
            self.skipTest("UNMEASURED, not passed: %s" % why)
        self.extra_env = dict(browser_env(path, self.extra_env), FAKE_BROWSER_COMMAND=json.dumps(BROWSER_COMMAND),
                              **({"FAKE_BROWSER_GOES": goes} if goes else {}))

    def test_a_real_helper_browser_launch_ends_clean_with_its_probe_refused_and_recorded(self):
        self.with_a_real_browser()
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "python3 scripts/drive_browser.py"})
        self.assertEqual(self.said(), ["page loaded"])
        egress = rec["egress"]
        self.assertEqual((egress["destinations"], egress["unnamed"]), ([], []), egress)
        self.assertEqual(self.events(rid, "report"), [])
        if self.withheld(egress):
            # The record of the refusal is a line this Mac may not have written either.
            self.assertIn(self.refused(egress), ([], [(BROWSER, 443, True)]), egress)
            return self.assert_nothing_found_on_a_mac_that_withheld(rid, sha, egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertEqual(self.refused(egress), [(BROWSER, 443, True)])
        self.assertGreaterEqual(len(self.events(rid, "refused")), 1)
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    def test_a_real_helper_browser_reaching_outside_by_tcp_is_still_not_clean(self):
        # The control with the real browser: a TCP connection to an address off this machine is
        # reported, named and not clean, whatever the refusal rule did to its probe.
        self.with_a_real_browser(goes="outside")
        rid, sha, rec = self.run_to_receipt("local", commands={"drive": "python3 scripts/drive_browser.py"})
        egress = rec["egress"]
        named = [d for d in egress["destinations"] if d["address"] == "192.0.2.1"]
        if not named:
            # Only a Mac that withheld reports may fail to name it, and then the run is never clean.
            self.assertTrue(self.withheld(egress), (self.said(), egress))
            return self.assert_only_what_was_seen_on_a_mac_that_withheld(
                rid, sha, egress, [(BROWSER, 8080)], [(BROWSER, 443, True)])
        self.assertEqual(self.said(), ["192.0.2.1 named"])
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertEqual([(d["port"], d["processes"], d["allowed"]) for d in named], [(8080, [BROWSER], False)])
        if self.withheld(egress):  # what was seen is never downgraded, and the gap is said beside it
            self.assertIn(WITHHELD, egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertIn("192.0.2.1", out["text"])

    @MEASURED
    def test_a_beat_program_that_cannot_be_signed_leaves_unmeasured(self):
        # Nothing then shows whether this Mac reports every connection, so nothing may read clean;
        # serve still runs under the reporting sandbox, so a connection that is seen still counts.
        self.extra_env = {"VERIFICATION_EGRESS_CODESIGN": "/usr/bin/false"}
        rid, sha, rec = self.run_to_receipt("local")
        egress = rec["egress"]
        self.assertEqual(egress["verdict"], "unmeasured", egress)
        self.assertIn("could not check that this Mac reports every connection", egress["why"])
        self.assertIn("could not be signed ad hoc (/usr/bin/false exit 1", egress["why"])
        self.assertEqual((egress["beats"]["fired"], egress["beats"]["reported"]), (0, 0), egress)
        self.assertTrue(rec.get("egress_sandbox"), "serve must still run under the reporting sandbox")
        self.assert_no_beat_program_left(rid)
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-unmeasured"])

    @unittest.skipUnless(NO_SANDBOX, "UNMEASURED, not passed: this machine has the reporting sandbox, and a run"
                         " here whose monitor cannot start serves nothing (test_receipt_folder)")
    def test_a_monitor_that_cannot_start_leaves_unmeasured(self):
        self.extra_env = {"VERIFICATION_EGRESS_LOG": "/nonexistent/log"}
        rid, sha, rec = self.run_to_receipt("local")
        egress = rec["egress"]
        self.assertEqual(egress["verdict"], "unmeasured", egress)
        self.assertTrue(egress["why"])
        self.assertEqual(rec["stopped_by"], "stop", "a monitor that cannot start must not stop the run")
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-unmeasured"])

    @MEASURED
    def test_a_report_stream_that_never_shows_the_canary_serves_nothing(self):
        fake_log = os.path.join(self.fake, "log")
        with open(fake_log, "w") as f:
            f.write(FAKE_LOG_SILENT)
        os.chmod(fake_log, 0o755)
        self.extra_env = {"VERIFICATION_EGRESS_LOG": fake_log}
        self.doc_over = {"timeouts": {"ready_s": 20, "ready_interval_s": 1, "max_run_s": 3600, "stop_s": 10,
                                      "egress_s": 2}}
        r = self.start(self.commit())
        self.assertEqual(r.returncode, 8, r.stderr)
        self.assertIn("egress-unavailable", r.stderr)
        self.assertIn("canary", r.stderr)
        rec = self.receipt(self.only_receipt_id())
        self.assertEqual((rec["stopped_by"], rec["serve_pid"]), ("egress_unavailable", None), rec)
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertFalse(os.path.exists(os.path.join(self.fake, "serve.pid")), "serve was started under no profile")
        if rec.get("egress_monitor_pgid"):
            self.assertEqual(live_members(rec["egress_monitor_pgid"]), [])


# What the fake setup reaches: an address of TEST-NET-3, which no host answers, and one that is
# this process's own. The listing a run takes at setup's end is of every program this user runs,
# so the same suite run at once from another checkout must not be holding this run's address.
REGISTRY = "203.0.113.%d" % (1 + os.getpid() % 254)


class SetupTests(RunFixture):
    """The project's setup command (claude-config#5343), in whole runs: it runs in the worktree to
    its end before serve is started, under a profile of its own, and what it reaches is judged
    against egress.setup_allow and never against the app's egress.allow, which judges serve and
    the drive helper exactly as it did. A setup that fails, is ended at its limit or is stopped
    starts no serve, and that run never reads clean."""

    run_to_receipt = EgressTests.run_to_receipt
    wait_for_named = EgressTests.wait_for_named
    withheld = EgressTests.withheld
    merge_verdict = EgressTests.merge_verdict
    events = EgressTests.events

    def setUp(self):
        super().setUp()
        self.wait_until_nothing_holds(REGISTRY)

    def wait_until_nothing_holds(self, address, within=60):
        """Wait on the condition, up to a limit: no program this user runs holding a connection to
        `address`. A helper the test before left running holds one for a moment after its run is
        stopped, and the next run's listing at setup's end would find it. Where no listing can be
        read here (no lsof, as on a Linux runner), that listing cannot be read either, so a held
        connection cannot reach the next run and there is nothing to wait for."""
        deadline = time.monotonic() + within
        while True:
            try:
                sockets = egress.open_sockets()
            except egress.Unavailable:
                return
            holding = [(o["process"], o["pid"]) for o in sockets if o["address"] == address]
            if not holding:
                return
            if time.monotonic() >= deadline:
                self.fail("a connection to %s was still held %ss into this test, by %s" % (address, within, holding))
            time.sleep(0.1)

    def setting_up(self, how="", allow=(), setup_allow=None, **timeouts):
        """A project whose setup does `how` (FAKE_SETUP), with these two lists and timeouts."""
        self.extra_env = dict(self.extra_env, FAKE_SETUP=how, FAKE_SETUP_HOST=REGISTRY)
        lists = {"allow": list(allow)}
        if setup_allow is not None:
            lists["setup_allow"] = list(setup_allow)
        self.doc_over = {"egress": lists, "timeouts": dict({"ready_s": 20, "ready_interval_s": 1, "max_run_s": 3600,
                                                            "stop_s": 10}, **timeouts)}
        return {"setup": SETUP_COMMAND}

    def setup_ran(self):
        with open(os.path.join(self.fake, "setup-ran")) as f:
            return f.read().splitlines()

    def by_setup(self, egress):
        """(address, allowed, when) of each destination the receipt says setup reached."""
        return [(d["address"], d["allowed"], d["when"]) for d in egress["destinations"] if d.get("by") == "setup"]

    def by_the_app(self, egress):
        return [(d["address"], d["allowed"]) for d in egress["destinations"] if "by" not in d]

    def listing(self, egress):
        """What the receipt says of the listing of open connections taken at setup's end, which
        must have been taken in every run whose setup ended."""
        taken = egress["setup"]["open_connections"]
        self.assertEqual((taken["state"], taken["why"]), ("taken", None), egress)
        return taken

    def wait_for_the_app_to_be_named(self, rid, address):
        """Wait on the condition, the monitor naming the address for a connection that is not
        setup's (a report with no `by`, or a line of the kernel's log tied to the run), never a
        fixed time. Setup's own report of the same address is in the log already, so the address
        alone says nothing. Ends too once a test connection has gone WITHHELD_AFTER_S unreported,
        as wait_for_named does, and the receipt then decides what the run read."""
        path = os.path.join(self.home, "receipts", rid, "egress.jsonl")
        deadline = time.monotonic() + 60
        unreported_since = {}
        while time.monotonic() < deadline:
            made, reported = set(), set()
            with open(path) as f:
                for line in f:
                    try:
                        ev = json.loads(line)
                    except ValueError:  # a line still being written
                        continue
                    if address in (ev.get("addresses") or ()) and (
                            (ev.get("event") == "report" and "by" not in ev)
                            or (ev.get("event") == "kernel" and ev.get("whose") == "run")):
                        return
                    if ev.get("event") == "beat-fired":
                        made.add(ev["beat"])
                    elif ev.get("event") == "beat":
                        reported.add(ev["beat"])
            now = time.monotonic()
            for beat in made - reported:
                unreported_since.setdefault(beat, now)
            if any(now - since >= WITHHELD_AFTER_S for beat, since in unreported_since.items() if beat not in reported):
                return
            time.sleep(0.05)
        self.fail("the monitor never named %s for the app in %s" % (address, path))

    def refused_start(self, sha, kind="setup-failed"):
        """A start that setup ended: what it said, and the run's receipt."""
        r = self.start(sha)
        self.assertEqual(r.returncode, 8, r.stderr)
        self.assertIn("verification: %s:" % kind, r.stderr)
        rec = self.receipt(self.only_receipt_id())
        return r, rec

    def assert_nothing_was_served(self, rec, stopped_by="setup_failed"):
        self.assertEqual((rec["stopped_by"], rec["serve_pid"], rec["serve_pgid"]), (stopped_by, None, None), rec)
        self.assertFalse(os.path.exists(os.path.join(self.fake, "serve.pid")), "serve was started after a setup that"
                         " did not run to its end")
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])
        self.assertIsNone(rec["egress"].get("measured_to"), rec["egress"])
        self.assertIsNone(rec["setup_pgid"], rec)
        self.assertEqual(live_members(rec["setup_pid"]), [], "setup's process group outlived the run")
        self.assertTrue(rec["worktree_removed"], rec)
        self.assertTrue(os.path.exists(os.path.join(self.fake, "stop-ran")), "the project's stop command never ran")

    @MEASURED
    def test_setup_runs_in_the_worktree_to_its_end_before_serve_and_one_that_reaches_nothing_is_clean(self):
        rid, sha, rec = self.run_to_receipt("local", commands=self.setting_up())
        self.assertEqual(self.setup_ran(), [rec["worktree"], "before serve"])
        self.assertEqual((rec["setup_exit"], rec["setup_pgid"]), (0, None), rec)
        self.assertTrue(rec["setup_pid"] and rec["setup_pid"] != rec["serve_pid"], rec)
        with open(os.path.join(self.home, "receipts", rid, "setup.log")) as f:
            self.assertEqual(f.read(), "setup says: nothing to do\n")
        egress = rec["egress"]
        self.assertEqual((egress["setup"]["state"], egress["setup"]["why"]), ("ended", None), egress)
        self.assertEqual(egress["setup"]["allowed_hosts"], ["127.0.0.1", "localhost", "::1"])
        self.assertEqual(egress["allowed_hosts"], ["127.0.0.1", "localhost", "::1"])
        self.assertEqual(egress["destinations"], [], egress)
        if self.withheld(egress):
            return self.assertIn(egress["verdict"], ("clean", "unmeasured"), egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertIn("none from setup", egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    @MEASURED
    def test_setup_reaching_a_host_on_its_own_list_is_clean_and_the_record_says_it_was_setup(self):
        rid, sha, rec = self.run_to_receipt("local", commands=self.setting_up("reach", setup_allow=[REGISTRY]))
        egress = rec["egress"]
        self.assertEqual(egress["allowed_hosts"], ["127.0.0.1", "localhost", "::1"], "setup's host joined the app's list")
        self.assertEqual(egress["setup"]["allowed_hosts"], ["127.0.0.1", "localhost", "::1", REGISTRY])
        self.assertEqual(self.by_the_app(egress), [], egress)
        if self.withheld(egress):
            self.assertLessEqual(set(self.by_setup(egress)), {(REGISTRY, True, "during")}, egress)
            self.assertEqual(self.listing(egress)["held"], [], egress)
            return self.assertIn(egress["verdict"], ("clean", "unmeasured"), egress)
        sys.stderr.write("[setup's reach was measured, with the kernel's connection log %s] " % egress["kernel"]["state"])
        self.assertEqual(self.by_setup(egress), [(REGISTRY, True, "during")], egress)
        self.assertEqual(egress["verdict"], "clean", egress)
        self.assertEqual(self.listing(egress)["held"], [], egress)
        self.assertIn("%s port 9 (%s, by setup)" % (REGISTRY, REGISTRY), egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual((out["problems"], out["decision"]), ([], "allow"))

    @MEASURED
    def test_the_app_reaching_the_host_setup_may_reach_is_not_clean_in_a_run_whose_setup_reached_it_too(self):
        # Setup and the app both connect out, to one host that is on setup's list alone.
        self.extra_env = dict(self.extra_env, FAKE_CONNECT="outside", FAKE_OUTSIDE=REGISTRY)
        sha = self.commit(**self.setting_up("reach", setup_allow=[REGISTRY]))
        r = self.start(sha)
        self.assertEqual(r.returncode, 0, r.stderr)
        rid = json.loads(r.stdout)["receipt_id"]
        d = self.run_cli("drive", rid, "--area", "invoices", "--", "open", "/invoices")
        self.assertEqual(d.returncode, 0, d.stderr)
        self.wait_for_the_app_to_be_named(rid, REGISTRY)
        s = self.run_cli("stop", rid)
        self.assertEqual(s.returncode, 0, s.stderr)
        egress = self.receipt(rid)["egress"]
        if self.by_the_app(egress) != [(REGISTRY, False)]:
            # Only a Mac that withheld the app's report may fail to name it by one, and the run is
            # then never clean: the kernel's log names it where that was whole.
            self.assertTrue(self.withheld(egress), egress)
            return self.assertNotEqual(egress["verdict"], "clean", egress)
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("serve or the drive helper reached hosts outside egress.allow: %s port 9" % REGISTRY, egress["why"])
        self.assertNotIn("setup reached hosts", egress["why"])
        self.assertLessEqual(set(self.by_setup(egress)), {(REGISTRY, True, "during")}, egress)
        if not self.withheld(egress):
            self.assertEqual(self.by_setup(egress), [(REGISTRY, True, "during")], egress)
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])
        self.assertIn(REGISTRY, out["text"])

    @MEASURED
    def test_setup_reaching_a_host_outside_its_list_is_not_clean_though_the_app_may_reach_that_host(self):
        rid, sha, rec = self.run_to_receipt("local", commands=self.setting_up("reach", allow=[REGISTRY]))
        egress = rec["egress"]
        self.assertEqual(self.by_the_app(egress), [], egress)
        if not self.by_setup(egress):
            self.assertTrue(self.withheld(egress), egress)
            return self.assertNotEqual(egress["verdict"], "clean", egress)
        self.assertEqual(self.by_setup(egress), [(REGISTRY, False, "during")], egress)
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("setup reached hosts outside egress.setup_allow: %s port 9" % REGISTRY, egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")
        self.assertEqual(sorted({p["kind"] for p in out["problems"]}), ["egress-not-clean"])

    @MEASURED
    def test_a_process_setup_left_running_that_reaches_setups_host_once_serve_is_up_is_not_clean(self):
        rid, sha, rec = self.run_to_receipt("local", wait_for=REGISTRY,
                                            commands=self.setting_up("linger", setup_allow=[REGISTRY]))
        egress = rec["egress"]
        if not self.by_setup(egress):
            self.assertTrue(self.withheld(egress), egress)
            return self.assertNotEqual(egress["verdict"], "clean", egress)
        self.assertEqual(self.by_setup(egress), [(REGISTRY, False, "after")], egress)
        self.assertEqual(egress["verdict"], "not-clean", egress)
        self.assertIn("after setup had ended", egress["why"])

    @MEASURED
    def test_a_connection_setup_opened_and_kept_open_into_serves_window_is_not_excused_by_setups_hosts(self):
        # A helper setup started in a session of its own connects to setup's host while setup runs
        # and holds the connection until the run is stopped: the served app could send through it.
        rid, sha, rec = self.run_to_receipt("local", commands=self.setting_up("keep", setup_allow=[REGISTRY]))
        self.assertTrue(os.path.exists(os.path.join(self.fake, "setup-kept")), "the fixture's helper never connected")
        with open(os.path.join(self.fake, "setup-kept")) as f:
            helper, group, session = map(int, f.read().split())
        # The helper is no member of setup's process group, which the supervisor ended, nor of its
        # session: only looking at who holds a connection finds it.
        self.assertNotIn(rec["setup_pid"], (group, session), "the fixture's helper stayed in setup's group")
        egress = rec["egress"]
        self.assertNotEqual(egress["verdict"], "clean", egress)
        # Whatever reports this Mac withheld: the listing does not rest on them.
        self.assertEqual([(h["address"], h["pid"], h["port"], h["protocol"]) for h in self.listing(egress)["held"]],
                         [(REGISTRY, helper, 9, "tcp")], egress)
        if not self.by_setup(egress):
            self.assertTrue(self.withheld(egress), egress)
            sys.stderr.write("[the kept connection's report was withheld, so only the listing named its holder] ")
            return
        sys.stderr.write("[the kept connection was reported, and recorded as %s] "
                         % sorted({when for a, ok, when in self.by_setup(egress)}))
        self.assertEqual(self.by_setup(egress), [(REGISTRY, False, "open")], egress)
        self.assertEqual([[h["pid"] for h in d["held_by"]] for d in egress["destinations"] if d.get("by") == "setup"],
                         [[helper]], egress)
        self.assertIn("still open when setup had ended", egress["why"])
        self.assertIn("(pid %d)" % helper, egress["why"])
        out = self.merge_verdict(rid, sha)
        self.assertEqual(out["decision"], "refuse")

    @MEASURED
    def test_the_reports_of_a_burst_setup_made_right_before_it_ended_are_all_placed_before_its_end(self):
        # The kernel folds repeats into one line that it writes later than the connections, and a
        # line stamped after setup's end would be judged as the app's. Five bursts, the last of
        # them as setup ends, and no report of any may land after the end.
        rid, sha, rec = self.run_to_receipt("local", commands=self.setting_up("burst", setup_allow=[REGISTRY]))
        egress = rec["egress"]
        reports = [e for e in self.events(rid, "report") if e.get("by") == "setup"]
        whens = sorted({e["when"] for e in egress["destinations"] + egress["unnamed"] if e.get("by") == "setup"})
        ended = self.events(rid, "setup-ended")
        self.assertEqual(len(ended), 1, ended)
        self.assertEqual([e for e in reports if e["t"] is None], [], "a report under setup's tag carried no time")
        sys.stderr.write("[setup's bursts: %d lines for %d connections reported of 1000 made, placed %s, the last"
                         " stamped %s s before setup's end] "
                         % (len(reports), sum(e["count"] for e in reports), whens,
                            "%.6f" % (ended[0]["t"] - max(e["t"] for e in reports)) if reports else "no"))
        # By the monitor's own log, whatever the verdict made of the run, and then by the verdict.
        self.assertEqual([e for e in reports if e["t"] > ended[0]["t"]], [], "stamped after setup's end: %s" % ended)
        # None placed after setup's end, and none left open: each burst's sockets are closed.
        self.assertLessEqual(set(whens), {"during"}, egress)
        self.assertNotIn("after setup had ended", egress["why"])
        if not reports:
            # Not one of the bursts was reported, so this run shows nothing of where a report lands,
            # and a monitor that lost a thousand reports must not have read clean.
            self.assertNotEqual(egress["verdict"], "clean", egress)

    def test_a_setup_that_fails_starts_no_serve_and_the_run_reads_unmeasured(self):
        r, rec = self.refused_start(self.commit(**self.setting_up("fail")))
        self.assertIn("it exited with 3", r.stderr)
        self.assertIn("setup says: fail", r.stderr)  # the end of setup.log, quoted
        self.assert_nothing_was_served(rec)
        self.assertEqual(rec["setup_exit"], 3, rec)
        self.assertIn("it exited with 3", rec["stop_detail"])
        if not NO_SANDBOX:
            self.assertEqual(rec["egress"]["setup"]["state"], "failed", rec["egress"])
            self.assertIn("it exited with 3", rec["egress"]["why"])
        out = self.merge_verdict(rec["receipt_id"], rec["head_sha"])
        self.assertEqual(out["decision"], "refuse")
        self.assertIn("egress-unmeasured", {p["kind"] for p in out["problems"]})

    def test_a_setup_that_never_ends_is_ended_at_its_limit_and_no_serve_is_started(self):
        r, rec = self.refused_start(self.commit(**self.setting_up("hang", setup_s=1)))
        self.assertIn("did not finish within 1s", r.stderr)
        self.assert_nothing_was_served(rec)
        self.assertIn("did not finish within 1s", rec["stop_detail"])
        if not NO_SANDBOX:
            self.assertEqual(rec["egress"]["setup"]["state"], "failed", rec["egress"])
            self.assertIn("did not finish within 1s", rec["egress"]["why"])

    def start_held_in_setup(self, **timeouts):
        """A `start` not waited for, of a run whose setup is held until this test lets go: the
        process, the run's receipt id and setup's pid, once setup has said it is running and the
        run's record names it."""
        self.hold()
        sha = self.commit(**self.setting_up("held", **timeouts))
        starting = children.start(self, self.cli("start", "--repo", self.repo, "--sha", sha, "--areas", "invoices"),
                                  env=self.env(), pass_fds=self.tie[:1], stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True, errors="replace")
        said = wait_for_file(os.path.join(self.fake, "setup.pid"), 120)
        self.assertIsNotNone(said, "setup never started")
        setup_pid, rid = int(said), self.only_receipt_id()
        # Setup can say it runs before the supervisor has written its number into the run's record,
        # and a record read then names no setup at all.
        named = wait_for(lambda: self.receipt(rid).get("setup_pgid") == setup_pid, 120)
        self.assertTrue(named, "the run's record never named setup (process %d): %s" % (setup_pid, self.receipt(rid)))
        self.assert_held_setup_running(setup_pid)
        return starting, rid, setup_pid

    def test_the_caller_going_away_while_setup_runs_ends_setup_and_starts_no_serve(self):
        starting, rid, _ = self.start_held_in_setup()
        self.cut_lifeline()
        out, err = starting.communicate(timeout=300)
        self.assertNotEqual(starting.returncode, 0, out)
        rec = self.receipt(rid)
        self.assert_nothing_was_served(rec, stopped_by="caller_gone")
        if not NO_SANDBOX:
            self.assertIn("a stop was asked for while it was still running", rec["egress"]["why"])

    def test_a_stop_asked_for_while_setup_runs_ends_setup_and_starts_no_serve(self):
        # A limit far past every wait in this test, so only the stop can be what ends setup.
        starting, rid, _ = self.start_held_in_setup(setup_s=SETUP_NEVER_S)
        s = self.run_cli("stop", rid)
        out, err = starting.communicate(timeout=300)
        self.assertNotEqual(starting.returncode, 0, out)
        rec = self.receipt(rid)
        self.assert_nothing_was_served(rec, stopped_by="stop")
        self.assertEqual(s.returncode, 0, s.stderr)
        if not NO_SANDBOX:
            self.assertIn("a stop was asked for while it was still running", rec["egress"]["why"])

    def test_a_stop_after_the_supervisor_was_killed_while_setup_ran_ends_setup_and_reads_unmeasured(self):
        starting, rid, setup_pid = self.start_held_in_setup()
        before = self.receipt(rid)
        self.assertEqual((before["setup_pid"], before["setup_pgid"]), (setup_pid, setup_pid), before)
        os.kill(before["supervisor_pid"], signal.SIGKILL)
        out, err = starting.communicate(timeout=300)
        self.assertNotEqual(starting.returncode, 0, out)
        self.assert_held_setup_running(setup_pid)  # else the stop has nothing to end, and this run shows nothing
        s = self.run_cli("stop", rid)
        rec = self.receipt(rid)
        self.assertEqual((rec["stopped_by"], rec["serve_pid"]), ("recovered", None), (s.stderr, rec))
        self.assertEqual(live_members(setup_pid), [], "setup outlived the stop of its run")
        self.assertFalse(os.path.exists(os.path.join(self.fake, "serve.pid")), "serve was started")
        self.assertEqual(rec["egress"]["verdict"], "unmeasured", rec["egress"])

    def test_a_held_setup_that_ends_while_its_test_still_holds_it_is_named_with_why(self):
        starting, rid, setup_pid = self.start_held_in_setup()
        os.kill(setup_pid, signal.SIGTERM)  # the planted early end
        self.assertEqual(wait_group_empty(setup_pid), [], "the planted end did not end setup")
        out, err = starting.communicate(timeout=300)  # the run ends itself, its setup having failed
        self.assertNotEqual(starting.returncode, 0, out)
        said = "ended while its test still held it: signal %d" % signal.SIGTERM
        with self.assertRaisesRegex(AssertionError, said):
            self.assert_held_setup_running(setup_pid)
        # The same check tearDown makes, which fails a test that never looked.
        with self.assertRaisesRegex(AssertionError, said):
            self.let_go()

    def test_what_setup_leaves_running_in_its_own_group_is_ended_before_serve_is_started(self):
        r = self.start(self.commit(**self.setting_up("leave")))
        self.assertEqual(r.returncode, 0, r.stderr)
        rec = self.receipt(json.loads(r.stdout)["receipt_id"])
        self.assertTrue(os.path.exists(os.path.join(self.fake, "setup-left.pid")), "the fixture's setup left nothing")
        self.assertEqual(live_members(rec["setup_pid"]), [], "what setup left in its group was running beside serve")
        self.assertEqual((rec["setup_exit"], rec["setup_pgid"], rec["setup_left"]), (0, None, True), rec)
        self.assertTrue(rec["serve_pid"], rec)


@MEASURED
class LedgerClosedTests(unittest.TestCase):
    """What the ledger's rules do in a real sandbox (claude-config#5267). A line in the ledger
    excuses a connection, so nothing that runs under a run's profiles may write one by any way a
    file can be changed, and everything else it writes is written as under no sandbox. The folder
    here is a throwaway one: some of these ways move the folders above it."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.top = os.path.realpath(self.tmp.name)
        self.above = os.path.join(self.top, "home", "kept")
        self.folder = os.path.join(self.above, "ledger")
        self.out = os.path.join(self.top, "out")
        os.makedirs(self.folder)
        os.makedirs(self.out)
        self.file = os.path.join(self.folder, "a-run.jsonl")
        with open(self.file, "w") as f:
            f.write("kept\n")

    def tried(self, profile, *ways, named=None, target=None, **env):
        path = os.path.join(self.top, "p.sb")
        with open(path, "w") as f:
            f.write(profile)
        r = subprocess.run(["/usr/bin/sandbox-exec", "-f", path, sys.executable, "-c", FORGE,
                            target or os.path.join(named or self.folder, "a-run.jsonl"), self.out] + list(ways),
                           capture_output=True, text=True, env=dict(os.environ, **env), timeout=60)
        self.assertEqual(r.returncode, 0, r.stderr)
        return dict(line.split(" ", 1) for line in r.stdout.splitlines())

    def kept(self):
        with open(self.file) as f:
            return f.read()

    def test_the_ways_tried_here_do_change_a_folder_no_rule_names(self):
        # The control: under a sandbox with no rule for the folder each way lands, the last of them
        # by moving the folder above away and writing through a symlink put in its place.
        said = self.tried("(version 1)\n(allow default)\n", "append", "create", "link", "above-away")
        self.assertEqual(said, {"append": "DONE", "create": "DONE", "link": "DONE", "above-away": "DONE"})
        self.assertTrue(os.path.islink(self.above))
        self.assertEqual(self.kept(), "forged\n")

    def test_every_profile_refuses_every_way_to_change_the_ledger(self):
        for text in (egress.profile_text, egress.drive_profile_text, egress.canary_profile_text):
            with self.subTest(profile=text.__name__):
                said = self.tried(text("vg-egress-ledger-closed", self.folder), *FORGE_WAYS)
                self.assertEqual(said, {way: "EPERM" for way in FORGE_WAYS})
                self.assertEqual(self.kept(), "kept\n")
                self.assertEqual(sorted(os.listdir(self.folder)), ["a-run.jsonl"])
                self.assertFalse(os.path.islink(self.above))
                self.assertEqual(sorted(os.listdir(os.path.dirname(self.above))), ["kept"])

    def test_a_symlink_on_the_way_to_the_ledger_cannot_be_taken_away_and_a_folder_put_in_its_place(self):
        link = os.path.join(self.top, "first")
        os.symlink(self.above, link)
        named = os.path.join(link, "ledger")
        said = self.tried("(version 1)\n(allow default)\n", "name-away", named=named, FORGE_NAME=link)
        self.assertEqual((said, os.path.islink(link)), ({"name-away": "DONE"}, False), "the control")
        shutil.rmtree(link)
        os.symlink(self.above, link)
        said = self.tried(egress.profile_text("vg-egress-ledger-closed", named), "append", "name-away",
                          named=named, FORGE_NAME=link)
        self.assertEqual(said, {"append": "EPERM", "name-away": "EPERM"})
        self.assertTrue(os.path.islink(link))
        self.assertEqual(self.kept(), "kept\n")

    def test_what_is_beside_and_above_the_ledger_is_written_as_under_no_sandbox(self):
        # The folders above are refused as names only. A program that makes a folder by walking
        # down from the root still finds each of them there, as /bin/mkdir -p does.
        said = self.tried(egress.drive_profile_text("vg-egress-ledger-closed", self.folder),
                          "beside", "mkdir-p", "mkdir-there")
        self.assertEqual(said, {"beside": "DONE", "mkdir-p": "DONE", "mkdir-there": "EEXIST"})
        self.assertTrue(os.path.isdir(os.path.join(self.above, "made", "deep")))

    # What a run's harness runs and trusts is kept in a folder of the run's own inside the
    # ledger's: its beat program, its profiles and what its drive calls run under.

    def a_runs_file(self):
        run = os.path.join(self.folder, "20261023T230000Z-0123456-abcdef.run")
        os.makedirs(run)
        with open(os.path.join(run, "egress-beat"), "w") as f:
            f.write("kept\n")
        return os.path.join(run, "egress-beat")

    def test_the_ways_tried_on_a_runs_own_folder_do_change_one_no_rule_names(self):
        program = self.a_runs_file()
        said = self.tried("(version 1)\n(allow default)\n", "symlink-in", "aboves-away", target=program, FORGE_TOP=self.top)
        self.assertEqual(said, {"symlink-in": "DONE", "aboves-away": "DONE"})
        self.assertEqual(os.listdir(self.top).count("home.moved"), 1)
        moved = os.path.join(self.top, "home.moved", "kept.moved", "ledger.moved", os.path.basename(os.path.dirname(program)) + ".moved")
        self.assertTrue(os.path.islink(os.path.join(moved, "egress-beat")))
        with open(os.path.join(moved, "egress-beat")) as f:
            self.assertEqual(f.read(), "forged\n")

    def test_every_profile_refuses_every_way_to_change_what_a_run_keeps_in_its_own_folder(self):
        program = self.a_runs_file()
        run = os.path.dirname(program)
        ways = FORGE_WAYS + ("symlink-in", "aboves-away")
        for text in (egress.profile_text, egress.drive_profile_text, egress.canary_profile_text):
            with self.subTest(profile=text.__name__):
                said = self.tried(text("vg-egress-ledger-closed", self.folder), *ways, target=program, FORGE_TOP=self.top)
                self.assertEqual(said, {way: "EPERM" for way in ways})
                with open(program) as f:
                    self.assertEqual(f.read(), "kept\n")
                self.assertFalse(os.path.islink(program))
                self.assertEqual(os.listdir(run), ["egress-beat"])
                self.assertEqual(sorted(os.listdir(self.folder)), [os.path.basename(run), "a-run.jsonl"])
                self.assertEqual((os.listdir(self.above), os.listdir(os.path.dirname(self.above))), (["ledger"], ["kept"]))
                self.assertNotIn("home.moved", os.listdir(self.top))

    def test_the_monitor_and_the_drive_harness_which_run_under_no_profile_still_write_it(self):
        self.tried(egress.profile_text("vg-egress-ledger-closed", self.folder), "append")
        path = os.path.join(self.folder, "20261023T230000Z-0123abcd.jsonl")
        egress.ledger_write(path, "beat-1", "fired")
        self.assertEqual(sorted(egress.ledger_read(path)), ["beat-1"])


if __name__ == "__main__":
    unittest.main()
