import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { CLEANUP_ANSWERS, MAX_REASON, cleanupQuestion } from '../hooks/branchasked.ts'
import { DIALOG_CUT, LENGTHS, PLACES, READS, mainSentence, ownFiles, reasonOf } from './branch-question-states.ts'

describe('the cleanup question at the lengths of real names, and past them', () => {
  const cleanupSeen = { sentences: 0, alone: 0, refused: 0 }
  for (const l of LENGTHS)
    for (const [read, state] of READS)
      test(`at ${l.title} lengths, ${read}, wherever the cleanup question is not in lines it is main's sentence word for word, or main's sentence is past the dialog's cut and nothing is asked`, () => {
        const faults: string[] = []
        for (const [place, root] of PLACES)
          for (const recommend of CLEANUP_ANSWERS)
            for (const reason of [reasonOf(1), reasonOf(80), reasonOf(MAX_REASON)])
              for (let n = 1; n <= 40; n++) {
                const files = ownFiles(n)
                const at = `${place}, ${n} files, "${recommend}", a reason of ${reason.length}`
                const d = cleanupQuestion({ branch: l.branch, root: l[root], files, state, recommend, reason })
                const whole = mainSentence(l.branch, files, reason)
                const named = mainSentence(l.branch, files, `Claude recommends "${recommend}": ${reason}`)
                if ('question' in d ? d.question.includes('\n') : d.fault.split('; and as one sentence').length === 1) continue
                if ('question' in d) {
                  cleanupSeen.sentences++
                  if (named.length > DIALOG_CUT) cleanupSeen.alone++
                  if (d.question !== (named.length <= DIALOG_CUT ? named : whole)) faults.push(`${at}: asked in other words than main's sentence`)
                  if (d.question.length > DIALOG_CUT) faults.push(`${at}: asked at ${d.question.length} characters, past the cut`)
                  if (JSON.stringify(d.opens.files) !== JSON.stringify(files)) faults.push(`${at}: hands back other files than it names`)
                  continue
                }
                cleanupSeen.refused++
                if (whole.length <= DIALOG_CUT) faults.push(`${at}: not asked, though main's sentence is ${whole.length} characters`)
                const cut = (r: string) => cleanupQuestion({ branch: l.branch, root: l[root], files, state, recommend, reason: r })
                if (d.room > 0 && !('question' in cut(reason.slice(0, d.room)))) faults.push(`${at}: not asked with the reason cut to ${d.room}`)
                if (d.room > 0 && 'question' in cut(reason.slice(0, d.room + 1))) faults.push(`${at}: asked with one character more than ${d.room}`)
                if (d.room > 0 && !('question' in cut('w'.repeat(d.any)))) faults.push(`${at}: not asked with another reason of ${d.any}`)
                if (d.room === 0 && mainSentence(l.branch, files, 'x').length <= DIALOG_CUT) faults.push(`${at}: no reason is said to fit, and one character does`)
              }
        expect(faults).toEqual([])
      })

  test("the cleanup questions compared with main's sentence hold many asked in it, some with the reason alone, and many not asked", () => {
    expect([cleanupSeen.sentences > 1000, cleanupSeen.alone > 10, cleanupSeen.refused > 50]).toEqual([true, true, true])
  })
})
