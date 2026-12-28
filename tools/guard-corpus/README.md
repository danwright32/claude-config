# Guard corpus tools

These scripts make `tests/fixtures/guard-corpus/` (claude-config#5329): the Bash commands a guard
refused, read from this Mac's transcripts, stripped of every private name and labeled.
`tests/guard-corpus-replay.mjs` replays the result, and `tests/test-guard-corpus-replay.sh` holds
it to today's guards.

The raw commands are private. Every script reads and writes them in the folder `GUARD_CORPUS_WORK`
names, which must be outside the repository, and none of them writes into the repository except
`write_fixture.py`, into the folder it is handed.

No name to scrub is written here. `names.py` reads them when a script runs: the folders and
repositories of this Mac's `~/.claude/projects.local.txt` (or the file `GUARD_CORPUS_PROJECTS`
names), the origin of each checkout that list holds, and two files it reads from the work folder
and from `~/.claude/state/guard-corpus` (or the folder `GUARD_CORPUS_PRIVATE` names), the folder
the Mac keeps them in for good, which no sync carries: `private-names.txt`, for the people,
vendors, files and figures the project list leaves out, and `private-slugs.txt`, the repositories
the commands themselves name, which `build_fixture.py` writes to the work folder. Copy both to the
folder kept for good after a run, so the suite's scan knows them on every later run.
`tests/test-guard-corpus-tools.sh` fails when a script, a suite or a set file holds one.

From the project list it takes every word of three letters or more in each entry's path and in each
repository's owner and name, but for the words of `GENERIC`, which a path shares with ordinary code
(`apps`, `project`, and since claude-config#5618 `non` and `repo`). Scrubbing one of those would
change what a guard reads, and a repository's name is replaced whole wherever it stands, so none of
them is left from one. An entry names a repository only as `repo owner/name`. A word after "repo"
with no owner is prose and adds no name, so a repository written without its owner is known only by
its checkout's folder and origin, or by a line of `private-names.txt`.

A name, a file or a figure that a review quotes from a work repository goes in that
`private-names.txt`, one lower case entry to a line, and never in a test: the fixtures of the suite
are invented text.

## What the stripping keeps

`sanitize.py` replaces every repository name whole, with its owner, before it judges any word, so
no piece of one is kept for being an ordinary word. Then a word is kept by where it sits:

- inside a quoted run, heredoc body or comment of three words or more, no word and no figure;
- in a path, only the names the guards look for;
- in a made up name of three or more words joined by dashes or underscores (a test, a branch, a
  constant), only those names and the words a secret's name is told by, unless the guards' own
  code holds the whole name;
- anywhere else, the public vocabulary: shell, git and gh words, and the words of the guards' code.

A guard can read the words of a long run, so stripped that hard a command can lose the verdict its
original got. `settle.py` finds, by replaying, the least such a command must keep: which lines of
which long runs stay at the public vocabulary. A kept line still holds no name.

## Order of a run

Each step is one command, run with `python3 -I` and `GUARD_CORPUS_WORK` set.

1. `extract.py`: every refused or held Bash command of the last 30 days, to `raw.jsonl`.
2. `prep_raw.py`: the replay's inputs, `raw-three.jsonl`, `raw-area.jsonl` and `raw-roots.txt`.
3. Replay the raw commands, so each stripped command can be held to its original's verdict:
   `node tests/guard-corpus-replay.mjs <checkout> --mods <copy of payload/mods> --entries raw-three.jsonl --home <home> --roots-file raw-roots.txt > raw-three.out`,
   and the same for `raw-area.jsonl` with `--guards area`, to `raw-area.out`.
   The suite shows how the copy of the mods is made.
4. `settle.py start`, then replay `try.jsonl` to `try.out` (with no `--home` and no roots) and run
   `settle.py next`, again and again until it prints `settled`. It writes `levels.json`.
5. `build_fixture.py`: strip (`sanitize.py`, as `levels.json` says), label (`label.py`) and merge,
   to `cand.jsonl`.
6. Replay `cand.jsonl` the same way as `try.jsonl`, to `cand.out`.
7. `compare.py`: every stripped command must get its original's verdict from its own guard.
8. `write_fixture.py <folder>`: the three committed files, and `figures.txt` in the work folder.
9. `scan.py <files>`: the private names, pieces of a repository's name, repositories that are no
   stand in and value shapes, looked for in what is about to be committed. Its output names what
   it found, so it stays on this Mac.

`measured.json` holds what the replay suite checks: the figures under `today`, and `in_set`, the
refusals per guard the set holds. Its `window` and `found` are a record of one extraction from the
transcripts, which nothing can compute again from the repository, so nothing checks them.

`rows.py` holds what those steps share: which raw rows are chosen and how a verdict is read.
`count_kept.py <set file>` counts the words a set still holds inside long runs and the paths that
hold a word the guards do not look for.
`refusals.py` is the scan of the transcripts and the narrow test of whether a command only reads.
