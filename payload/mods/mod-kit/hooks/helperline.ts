// Whether a command line, as it was written, is the merge helper installed in the home folder's
// .claude, run plainly. A guard that trusts the helper's own gates asks this, since those gates are
// the installed ones only where nothing in the line can swap them. It reads the line's text alone
// and asks nothing of the engine, so a mod keeps a byte for byte copy of this file at
// hooks/mod-kit/helperline.ts and reads with that copy.
//
// The line is held to one shape, and anything outside it is no plain line, harmless or not:
// - at most one change of folder first, to a folder written out, joined by `&&` so the helper
//   runs only in that folder;
// - then the copy installed in the home folder's .claude, spelled from `~`, `$HOME` or the home
//   folder's own path (`home`, when the caller knows it), run by itself or handed to bash, with
//   at most rtk in front. A checkout's copy can be edited by the session about to run it, and a
//   project's own .claude folder is a checkout;
// - then the pull request's number and the helper's flags, but for the one naming a file it
//   writes, and at most the two streams joined. A pipe is outside the shape: the session is told
//   the exit of the pipe's last program, never the helper's.
// So nothing in the line can set a variable, write a file, define a command or name another
// program for the helper to run under: each of those can swap the gates the helper asks, the
// programs it finds, or the folder `~` names.

const INSTALLED_HELPER = '/.claude/hooks/lib/merge-when-ready.sh'
const forRegExp = (text: string) => text.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&')
// The pieces a plain line may be made of. None can assign a variable, redirect or run a command:
// a word holding `$`, a backquote, a bracket, a brace, `<`, `>`, `*`, `?`, `!` or `\` fits none of
// them, but for the spellings of the helper listed below. A shell rewrites two of them and only as
// written here: a folder's leading `~/`, and a folder wholly in quotes, whose quotes hold nothing
// but letters, digits, `_ . / -` and spaces.
const GAP = '[ \\t]'
const FOLDER = `(?:(?:~\\/)?[A-Za-z0-9_.\\/][A-Za-z0-9_.\\/-]*|"[A-Za-z0-9_.\\/][A-Za-z0-9_.\\/ -]*"|'[A-Za-z0-9_.\\/][A-Za-z0-9_.\\/ -]*')`
const REPO = '[A-Za-z0-9_.-]+\\/[A-Za-z0-9_.-]+'
const PR_NUMBER = '[0-9]+'
// The pull request's number and the helper's own flags, but for the one naming a file it writes.
const FLAG = `(?:${PR_NUMBER}|(?:--repo|-R)${GAP}+${REPO}|--repo=${REPO}|--squash|-s|--merge|-m|--rebase|-r|--delete-branch|-d|--first)`
const helperLine = (home?: string): RegExp => {
  const folder = home?.replace(/\/+$/, '')
  const homes = ['~', '$HOME', '${HOME}', '"$HOME', '"${HOME}', ...(folder && /^\/[A-Za-z0-9_.\/-]+$/.test(folder) ? [folder, `"${folder}`] : [])]
  const helper = homes.map(h => forRegExp(`${h}${INSTALLED_HELPER}${h.startsWith('"') ? '"' : ''}`)).join('|')
  return new RegExp(
    `^${GAP}*(?:cd${GAP}+${FOLDER}${GAP}*&&${GAP}*)?(?:rtk${GAP}+)?(?:(?:\\/bin\\/)?bash${GAP}+)?(?:${helper})` +
      `(?:${GAP}+${FLAG})*(?:${GAP}+2>&1)?${GAP}*\\n?$`,
  )
}

/** Whether `raw`, a command line as written, is the installed merge helper run plainly. */
export const plainHelperLine = (raw: string, home?: string): boolean => helperLine(home).test(raw)
