"""The reader behind tools/check-mod-registry-caller.sh, which says what it holds and why."""
import os
import re
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ts_source as ts

ME = "check-mod-registry-caller"
REGISTRY = "session-registry"
mods = sys.argv[1]
contract = os.path.join(mods, REGISTRY, "types", "index.d.ts")
if not os.path.isfile(contract):
    print(f"{ME}: {contract} is missing, so there is no registry contract to hold and nothing was checked.", file=sys.stderr)
    sys.exit(2)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def line_of(text, at):
    return text.count("\n", 0, at) + 1


def rel(path):
    return os.path.relpath(path, mods)


findings = []

# 1. The contract.
DECLARED = re.compile(r"\bselfId\s*(\?)?\s*:\s*([^\n;,}]+)")
text = ts.strip_comments(read(contract))
declared = list(DECLARED.finditer(text))
contract_fault = None
if len(declared) != 1:
    contract_fault = f"declares selfId {len(declared)} times, where the list's one selfId is expected"
elif declared[0].group(1) or declared[0].group(2).strip() != "string":
    contract_fault = f"declares `{declared[0].group(0).strip()}`, where `selfId: string` is the only declaration that always names the caller"
if contract_fault:
    at = line_of(text, declared[0].start()) if declared else 1
    findings.append(f"{rel(contract)}:{at}: the registry's contract {contract_fault}")

# 2. The registry's own code.
ABSENT = re.compile(r"\bnull\b|\bundefined\b|\?\.|\?\?|\|\||\bas\b|!(?!=)")
for path in ts.mod_code(os.path.join(mods, REGISTRY)):
    code = ts.code_only(read(path), ts.is_jsx(path))
    for n, line in enumerate(code.split("\n"), 1):
        if re.search(r"\bselfId\b", line) and ABSENT.search(line):
            findings.append(
                f"{rel(path)}:{n}: the registry gives selfId on a line with `{ABSENT.search(line).group(0)}`, so a list could name no session: "
                "give it only the id the caller was found by, and refuse the list where there is none"
            )

# 3. The readers.
NULLABLE = re.compile(r"\bselfId\s*\?\s*:|\bselfId\s*:\s*[^,;)}\n]*\b(?:null|undefined|unknown|any)\b")
CAST = re.compile(r"\bas\s+unknown\s+as\s*\{\s*sessions\b|\bas\s+any\s*\)\s*\.\s*sessions\b")
SKIP = {"tests", ".claude-plugin", "node_modules"}
readers = {}
for name in sorted(os.listdir(mods)):
    mod = os.path.join(mods, name)
    if name == REGISTRY or not os.path.isfile(os.path.join(mod, ".claude-plugin", "plugin.json")):
        continue
    for base, dirs, files in os.walk(mod):
        dirs[:] = sorted(d for d in dirs if d not in SKIP)
        for f in sorted(files):
            if not f.endswith(ts.SOURCE) or ".test." in f:
                continue
            path = os.path.join(base, f)
            code = ts.code_only(read(path), ts.is_jsx(path))
            if not re.search(r"\bselfId\b", code):
                continue
            for m in NULLABLE.finditer(code):
                findings.append(
                    f"{rel(path)}:{line_of(code, m.start())}: {name} declares selfId in a type of its own as one that can be absent, "
                    "which the registry's cannot: read the registry's SessionsList in place of a private type"
                )
            for m in CAST.finditer(code):
                findings.append(
                    f"{rel(path)}:{line_of(code, m.start())}: {name} reads selfId and reaches sessions through a cast, "
                    "so the registry's contract does not hold what it reads: call $.sessions.list() as the contract types it"
                )
            for m in re.finditer(r"\.\s*selfId\b", code):
                readers.setdefault(name, []).append(f"{rel(path)}:{line_of(code, m.start())}")
                if contract_fault:
                    findings.append(f"{rel(path)}:{line_of(code, m.start())}: {name} can read a selfId that names no session, since the registry's contract allows one")

if not readers and not findings:
    print(f"{ME}: no mod in {mods} reads selfId, so nothing was checked, which is never a pass.", file=sys.stderr)
    sys.exit(2)
for f in findings:
    print(f"{ME}: {f}.")
if findings:
    sys.exit(1)
count = sum(len(v) for v in readers.values())
print(f"{ME}: {len(readers)} mods read selfId at {count} places ({', '.join(sorted(readers))}), and none can read a list that names no session")
