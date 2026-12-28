import { describe, expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { plainHelperLine } from '../hooks/helperline.ts'

const SOMEONE = `${'/Users'}/someone`
const RUN = 'bash ~/.claude/hooks/lib/merge-when-ready.sh'

describe('the merge helper installed in the home folder, typed plainly', () => {
  test('the installed copy run by itself or handed to bash, with its flags, is a plain line', () => {
    for (const line of [
      `${RUN} 12`,
      '~/.claude/hooks/lib/merge-when-ready.sh 12 --repo o/live --squash',
      `/bin/bash $HOME/.claude/hooks/lib/merge-when-ready.sh 12 --repo=o/live --first --delete-branch`,
      'bash "${HOME}/.claude/hooks/lib/merge-when-ready.sh" -R o/live -s -d 12',
      `rtk ${RUN} 12 --merge`,
      `cd checkout && ${RUN} 12 --rebase`,
      `cd "my checkout" && ${RUN} 12 2>&1`,
      `cd 'my checkout' && ${RUN} 12`,
      `cd ~/Apps/project && ${RUN} 12\n`,
      `bash ${SOMEONE}/.claude/hooks/lib/merge-when-ready.sh 12`,
      `bash "${SOMEONE}/.claude/hooks/lib/merge-when-ready.sh" 12`,
    ])
      expect([line, plainHelperLine(line, SOMEONE)]).toEqual([line, true])
  })
  test('another copy of the helper, and a home folder nobody gave, are no plain line', () => {
    for (const line of [
      'bash payload/hooks/lib/merge-when-ready.sh 12',
      'bash ./.claude/hooks/lib/merge-when-ready.sh 12',
      'bash ~/xclaude/hooks/lib/merge-when-ready.sh 12',
      'bash ~/.claude/hooks/lib/merge-when-readyxsh 12',
      `bash ${'/Users'}/other/.claude/hooks/lib/merge-when-ready.sh 12`,
    ])
      expect([line, plainHelperLine(line, SOMEONE)]).toEqual([line, false])
    const absolute = `bash ${SOMEONE}/.claude/hooks/lib/merge-when-ready.sh 12`
    expect(plainHelperLine(absolute)).toBe(false)
    expect(plainHelperLine(absolute, 'someone')).toBe(false)
    expect(plainHelperLine('bash someone/.claude/hooks/lib/merge-when-ready.sh 12', 'someone')).toBe(false)
    expect(plainHelperLine(`bash ${'/Users'}/some one/.claude/hooks/lib/merge-when-ready.sh 12`, `${'/Users'}/some one`)).toBe(false)
  })
  test('anything that sets a variable, writes a file, joins a second command or hides how it ended is no plain line', () => {
    for (const line of [
      `GH_TOKEN=x ${RUN} 12`,
      `env X=1 ${RUN} 12`,
      `${RUN} 12 --log out.txt`,
      `${RUN} 12 --log=out.txt`,
      `cd '$(pwd)' && ${RUN} 12`,
      `cd a~b && ${RUN} 12`,
      `cd =bash && ${RUN} 12`,
      `${RUN} 12 > out.txt`,
      `${RUN} 12 | tail -5`,
      `${RUN} 12 && echo done`,
      `${RUN} 12; echo done`,
      `cd checkout; ${RUN} 12`,
      `cd checkout || ${RUN} 12`,
      `cd $(pwd) && ${RUN} 12`,
      `cd "~/checkout" && ${RUN} 12`,
      `${RUN} 12 --repo "o/live"`,
      `${RUN} 12 --repo=o/live$(x)`,
      `${RUN} 12 2>&1 2>&1`,
      `${RUN} 12 2>&1 --squash`,
      `rtk rtk ${RUN} 12`,
      `sh ~/.claude/hooks/lib/merge-when-ready.sh 12`,
      `${RUN}\u00a012`,
      `${RUN} 12\r\n`,
      `${RUN} 12\n\n`,
    ])
      expect([line, plainHelperLine(line, SOMEONE)]).toEqual([line, false])
  })
})
