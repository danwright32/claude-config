import contextlib
import glob
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import children  # noqa: E402
import egress  # noqa: E402
from run_fixture import (  # noqa: E402
    HERE, NO_SANDBOX, RunFixture, wait_for, wait_not_running,
)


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


# What the fake setup reaches: an address of TEST-NET-3, which no host answers, and one that is
# this process's own. The listing a run takes at setup's end is of every program this user runs,
# so the same suite run at once from another checkout must not be holding this run's address.
REGISTRY = "203.0.113.%d" % (1 + os.getpid() % 254)


class EgressRun(RunFixture):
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

    def with_reports_dropped(self, which):
        """Have the monitor read the real stream with the sandbox's reports of `which` taken out."""
        fake_log = os.path.join(self.fake, "log")
        with open(fake_log, "w") as f:
            f.write("#!%s -I\n%s" % (sys.executable, FAKE_LOG_DROPPING))
        os.chmod(fake_log, 0o755)
        self.extra_env = dict(self.extra_env, VERIFICATION_EGRESS_LOG=fake_log, FAKE_LOG_DROPS=which)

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

    def reported(self, rid):
        """(process, port) of every connection the record says left this machine. Never a count: the
        kernel collapses repeats of one line, so a count is a lower bound."""
        return sorted({(e["process"], e["port"]) for e in self.events(rid, "report")})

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

    def with_a_real_browser(self, goes=None):
        path, why = real_browser()
        if not path:
            self.skipTest("UNMEASURED, not passed: %s" % why)
        self.extra_env = dict(browser_env(path, self.extra_env), FAKE_BROWSER_COMMAND=json.dumps(BROWSER_COMMAND),
                              **({"FAKE_BROWSER_GOES": goes} if goes else {}))
