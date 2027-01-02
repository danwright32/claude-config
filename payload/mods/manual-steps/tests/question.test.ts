import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { NOT_FOR_DAN, answeredIn, askAtEnd, askingIn, isAbout, isAskedIn, isSameQuestion, questionAtEnd, questionAtStop, questionEnd, questionHold, type Asking } from '../hooks/question.ts'
import { QUESTION_MARK } from '../hooks/turn.ts'
import { askFault } from '../hooks/mod-kit/shown.ts'
import { workOf } from './regex-work.ts'

const REFUSED_PICKER_REPLY = [
  'The import still needs your yes before it goes further. It only reads file names, sizes and dates.',
  'I tried to put this in a picker and the picker guard refused it.',
  'Can I list the files in `reports-inbox` once, using the "Harbor uploads" connection?',
].join('\n\n')

const NO_PICKER_REPLY = [
  'Both fixes loosen a guard, so I have changed nothing yet.',
  'Do you want me to file and build both fixes in the tools repository: machine time no longer asking the two versions question, and piped SQL on a local test database passing without asking?',
].join('\n\n')

describe('questionAtEnd', () => {
  test('the reply of 2026-12-30 that asked in plain text after its picker was refused ends on a question (#6073)', () => {
    expect(questionAtEnd(REFUSED_PICKER_REPLY)).toBe('Can I list the files in `reports-inbox` once, using the "Harbor uploads" connection?')
  })

  test('the reply of 2026-12-30 that never tried a picker ends on a question (#6073)', () => {
    expect(questionAtEnd(NO_PICKER_REPLY)).toBe(
      'Do you want me to file and build both fixes in the tools repository: machine time no longer asking the two versions question, and piped SQL on a local test database passing without asking?',
    )
  })

  test('a question followed by a line on what each answer does is still the question the reply ends on', () => {
    expect(questionAtEnd('The gap is small.\n\nShould I add the fix to the open pull request and merge once every check is green? If you would rather merge now, reply "merge now".')).toBe(
      'Should I add the fix to the open pull request and merge once every check is green?',
    )
  })

  test('two questions that end the reply are both given, in order', () => {
    expect(questionAtEnd('Nothing is pushed.\n\nAre you at the desk and ready to switch the inbound line back on? And may I skip the test gate for the design pages branch?')).toBe(
      'Are you at the desk and ready to switch the inbound line back on? And may I skip the test gate for the design pages branch?',
    )
  })

  test('the marks a question is written in are left off what is given', () => {
    expect(questionAtEnd('Done.\n\n- **Shall I save the three rules now?**')).toBe('Shall I save the three rules now?')
  })

  test('a reply that ends on a statement asks nothing', () => {
    expect(questionAtEnd('The deploy is live.\n\nGit status: pushed and merged.')).toBeNull()
    expect(questionAtEnd('')).toBeNull()
  })

  test('an offer that needs no answer is no question', () => {
    expect(questionAtEnd('The review is unread.\n\nI can go through the findings next if you want.')).toBeNull()
    expect(questionAtEnd('All merged.\n\nSay so if you want the report as a page too.')).toBeNull()
  })

  test('a question in an earlier paragraph, with the reply ending on something else, is not counted', () => {
    expect(questionAtEnd('Do you want the panel to show a warning?\n\nFour builders are still running.')).toBeNull()
  })

  test('a question the same reply answers is not counted', () => {
    expect(questionAtEnd('The fix is in.\n\n**Can we catch more than three?** Not in any useful way, because the other partners send clean leads.')).toBeNull()
    expect(questionAtEnd('It failed twice.\n\nWhy did it fail? The token had expired, and the retry used the same one.')).toBeNull()
  })

  test('a question quoted from somebody else is not counted', () => {
    expect(questionAtEnd('Riley replied in the thread.\n\nRiley asked "can we ship this on Friday?"')).toBeNull()
    expect(questionAtEnd('Riley replied in the thread.\n\nRiley asked \u201ccan we ship this on Friday?\u201d')).toBeNull()
    expect(questionAtEnd('The guard twice got past a "should this file be split first?" prompt.')).toBeNull()
  })

  test('a question inside a draft message is not counted', () => {
    expect(questionAtEnd('The draft is saved and nothing was sent. It reads:\n\n> Hey team. Can you raise our limit on the list call?\n> If you can, how high can it go?')).toBeNull()
    expect(questionAtEnd('The draft is saved:\n\n> @Sam do you want the two leads unblocked, or should we leave them?')).toBeNull()
  })

  test('a question inside a code block or a code span is not counted', () => {
    expect(questionAtEnd('The prompt it prints:\n\n```\nOverwrite the file? [y/N]\nContinue?\n```')).toBeNull()
    expect(questionAtEnd('The prompt it prints:\n\n```\nContinue?')).toBeNull()
    expect(questionAtEnd('The flag is read by `isReady?`')).toBeNull()
  })

  test('a question mark inside a link is not counted', () => {
    expect(questionAtEnd('I added the row: [the list](https://example.com/lists/F1?record_id=Rec1)')).toBeNull()
    expect(questionAtEnd('The page is at https://example.com/search?q=reports')).toBeNull()
  })

  test('a question followed by more than a line or two is taken as answered or explained, not asked', () => {
    const long = 'x'.repeat(260)
    expect(questionAtEnd(`Should I merge it now? ${long}.`)).toBeNull()
  })

  test('a question followed by a sentence counts only where it is put to Dan', () => {
    expect(questionAtEnd('What does the count mean? It is the rows the job read.')).toBeNull()
    expect(questionAtEnd('May the builder send the save again, once and unchanged? This covers only its own files.')).toBe('May the builder send the save again, once and unchanged?')
    expect(questionAtEnd('What would you like me to do? If it is the paint order, tell me where it lives.')).toBe('What would you like me to do?')
  })

  test('a question put to Dan and followed by a sentence, such as the recommendation, is the question the reply ends on (#6073)', () => {
    for (const [question, more] of [
      ['Which approach do you prefer, the hook or the mod?', 'I recommend the mod.'],
      ['How would you like to proceed?', 'My recommendation is the second.'],
      ['What do you think?', 'I would go with A.'],
      ['Does that work for you?', 'If so I will push it.'],
      ['Is this the direction you want?', 'Happy to adjust.'],
      ['Which do you want, A or B?', 'I recommend A.'],
      ['Ready for me to push?', 'The suite is green.'],
      ['Proceed with the migration?', 'It touches 4,000 rows.'],
      ['Merge now, or wait for the review?', 'I lean toward waiting.'],
      ['Any preference between the two?', 'Both pass.'],
      ['Sound good?', 'I will start once you say.'],
      ['Do you want A or B?', 'I recommend A.'],
      ['Are you OK with dropping the old table?', 'It cannot be put back.'],
    ] as const)
      expect(questionAtEnd(`Both are written up.\n\n${question} ${more}`)).toBe(question)
  })

  test('a question with its choices listed under it in the same paragraph is the question the reply ends on (#6073)', () => {
    expect(questionAtEnd('Both are written up.\n\nWhich do you want?\n- A: merge now\n- B: wait for the review')).toBe('Which do you want?')
  })

  test('a question the reply answers itself is still not counted, whoever it names (#6073)', () => {
    expect(questionAtEnd('Do you need the old table? No: nothing reads it since the move.')).toBeNull()
    expect(questionAtEnd('How did the count get there? The job read every row twice.')).toBeNull()
  })

  test('a decision asked for with no question mark is not read as a question: 11 of 43 such holds were right when measured (#6073)', () => {
    for (const asked of [
      'Let me know which one you want and I will build it.',
      'Tell me which option to take: A (merge now) or B (wait).',
      'Tell me which of the two you want',
      'Your call: merge now, or wait for the review.',
      'I will wait for your go-ahead before pushing.',
      'I need your decision on the retention window before I continue.',
      'Reply "yes" and I will apply the migration.',
    ])
      expect(questionAtEnd(`Both are written up.\n\n${asked}`)).toBeNull()
  })

  test('a polite closing, and a wait on something that is not Dan, ask for no decision (#6073)', () => {
    for (const closing of [
      'Let me know if anything looks off.',
      'Tell me if you want the report as a page too.',
      'Happy to adjust anything.',
      'I will wait for the build to finish before pushing.',
      'The job replies "yes" and the next one starts.',
    ])
      expect(questionAtEnd(`Both are written up.\n\n${closing}`)).toBeNull()
  })

  test('which kind of ask the reply ends on is told apart, so each kind can be counted (#6073)', () => {
    expect(askAtEnd('Done.\n\nShall I save the three rules now?')?.kind).toBe('ends')
    expect(askAtEnd('Done.\n\nWhich do you want, A or B? I recommend A.')?.kind).toBe('then-more')
    expect(askAtEnd('Done.\n\nShall I save the three rules now? This covers only its own files.')?.kind).toBe('then-more')
    expect(askAtEnd('Done.')).toBeNull()
  })
})

describe('a reply read as plain text, whatever its marks (#6073)', () => {
  const ADDRESS = 'https://a.example/b?c=1'
  const MARKS = {
    none: (words: string) => words,
    bold: (words: string) => `**${words}**`,
    italics: (words: string) => `_${words}_`,
    'inline code': (words: string) => `\`${words}\``,
    link: (words: string) => `[${words}](${ADDRESS})`,
  }
  type Mark = keyof typeof MARKS
  const NAMES = Object.keys(MARKS) as Mark[]
  const written = (mark: Mark, words: string): string => (mark === 'bold' || mark === 'italics' ? words : MARKS[mark](words))
  const read = (question: Mark, text: Mark, asked: string, [first, rest]: readonly [string, string]) => askAtEnd(`Both are in.\n\n${MARKS[question](asked)} ${MARKS[text](first)}${rest}`)

  const DO_ANYTHING = 'Do you need to do anything?'
  const ORDER = 'What is the better order?'

  test('each mark on the question, on the text after it, and on both: the question alone is asked, an answer passes and a recommendation holds', () => {
    const wrong: unknown[] = []
    const see = (shape: string, got: unknown, want: unknown) => {
      if (JSON.stringify(got) !== JSON.stringify(want)) wrong.push({ shape, got, want })
    }
    for (const question of NAMES) {
      const isCode = question === 'inline code'
      see(`${question} question alone`, askAtEnd(`Both are in.\n\n${MARKS[question](DO_ANYTHING)}`), isCode ? null : { question: written(question, DO_ANYTHING), kind: 'ends' })
      for (const text of NAMES) {
        const shape = `${question} question, ${text} text`
        see(`${shape}, answered`, read(question, text, DO_ANYTHING, ['No', ', nothing.']), null)
        see(`${shape}, recommended`, read(question, text, ORDER, ['My recommendation:', ' the short one.']), isCode ? null : { question: written(question, ORDER), kind: 'then-more' })
      }
    }
    expect(wrong).toEqual([])
  })

  test('a mark on one word of the question, or on its first, changes nothing but how that word is written', () => {
    for (const mark of NAMES) {
      const word = MARKS[mark]('reader')
      const first = MARKS[mark]('Should')
      expect({ mark, found: askAtEnd(`Both are in.\n\nShould the ${word} go first?`) }).toEqual({ mark, found: { question: `Should the ${word} go first?`, kind: 'ends' } })
      expect({ mark, found: askAtEnd(`Both are in.\n\n${first} the reader go first? It is ready.`) }).toEqual({ mark, found: { question: `${first} the reader go first?`, kind: 'then-more' } })
    }
  })

  test('a question mark after a link closes the question, and one inside it does not', () => {
    for (const asked of ['Can you check https://example.com/page?', 'Can you check https://example.com/a?b=1?', 'Can you check [the page](https://example.com/a?b=1)?', 'Can you check [the page](https://example.com/a "Is it up?")?', 'Can you check <https://example.com/a?b=1>?'])
      expect(askAtEnd(`It is up.\n\n${asked}`)).toEqual({ question: asked, kind: 'ends' })
    expect(askAtEnd('It is up.\n\n**Can you check https://example.com/page?**')).toEqual({ question: 'Can you check https://example.com/page?', kind: 'ends' })
    for (const said of ['It is at https://example.com/a?b=1', 'It is at https://example.com/a?b=1.', 'It is at [the page](https://example.com/a?b=1).', 'It is at [the page](https://example.com/a_(b)?c=1).'])
      expect(askAtEnd(`It is up.\n\n${said}`)).toBeNull()
  })

  test('a recommendation or an answer whose first words are marked is read as one', () => {
    expect(askAtEnd('Both are in.\n\nWhat is the better order? **My recommendation:** the short one.')).toEqual({ question: 'What is the better order?', kind: 'then-more' })
    expect(askAtEnd('Both are in.\n\nDo you need to do anything? **No**, nothing.')).toBeNull()
    expect(askAtEnd('Both are in.\n\nDo you need to do anything? ***No***, nothing.')).toBeNull()
  })

  test('a fenced block under the question reads the same with a blank line in it as without', () => {
    for (const lines of ['- old\n+ new', '- old\n\n+ new', '\n- old?\n\n\n+ new\n', Array.from({ length: 90 }, (_, k) => `line ${k}`).join('\n\n')]) {
      const block = `\`\`\`\n${lines}\n\`\`\``
      expect(askAtEnd(`Both are in.\n\nShall I apply this?\n${block}`)).toEqual({ question: 'Shall I apply this?', kind: 'ends' })
      expect(askAtEnd(`Both are in.\n\nShall I apply this?\n${block}\nIt is small.`)).toEqual({ question: 'Shall I apply this?', kind: 'then-more' })
      expect(askAtEnd(`Both are in.\n\nShall I apply this?\n${block}\nNo, the suite is red.`)).toBeNull()
    }
  })

  test('choices listed under a question are no answer to it, whichever comes first', () => {
    for (const list of ['- No, leave it\n- Yes, merge it', '1. No, leave it\n2. Yes, merge it', '* **Yes**, merge it\n* **No**, leave it'])
      expect(askAtEnd(`Both are in.\n\nShall I merge it?\n${list}`)).toEqual({ question: 'Shall I merge it?', kind: 'then-more' })
  })

  test('a bold label before the question leaves it put to Dan', () => {
    expect(askAtEnd('Both are in.\n\n**Order:** should the reader go first? It is ready.')).toEqual({ question: '**Order:** should the reader go first?', kind: 'then-more' })
    expect(askAtEnd('Both are in.\n\n- **Order** should the reader go first? It is ready.')).toEqual({ question: '**Order** should the reader go first?', kind: 'then-more' })
  })

  test('marks that mark nothing stay in the words, and code with a stop or a quotation mark in it ends no sentence', () => {
    for (const asked of ['Should I delete the *.log files?', 'Should I rename turn_read_far to turn_read?', 'Is 2 * 3 the size you want?', 'Shall I run `git add . && git push`?', 'Shall I set the label to `"Delete all`?', 'Shall I run ``a `b` c``?', 'Shall I run [the `check](https://a.example/b) now`?'])
      expect(askAtEnd(`Both are in.\n\n${asked}`)).toEqual({ question: asked, kind: 'ends' })
  })

  test('the stars of a path stay in the words, and the stars around a question do not', () => {
    const wrong: unknown[] = []
    const see = (written: string, question: string) => {
      const got = askAtEnd(`Both are in.\n\n${written}`)
      if (got?.question !== question || got.kind !== 'ends') wrong.push({ written, got })
    }
    for (const paths of ['src/*.ts and lib/*.ts', 'src/* and lib/*', '**/*.ts and docs/**', 'src/**/*.ts and lib/**/*.ts']) {
      const asked = `Should I delete ${paths}?`
      for (const written of [asked, `*${asked}*`, `**${asked}**`]) see(written, asked)
    }
    for (const written of ['*Shall I merge it?*', '**Shall I merge it?**']) see(written, 'Shall I merge it?')
    expect(wrong).toEqual([])
  })

  test('a star beside a slash opens no italics, so a question in italics that names a path is still read as put to Dan', () => {
    for (const asked of ['*Should the */5 job go first?*', '*Should the docs/* folder go first?*', '**Should the **/*.ts files go first?**'])
      expect({ asked, kind: askAtEnd(`Both are in.\n\n${asked} It is ready.`)?.kind }).toEqual({ asked, kind: 'then-more' })
  })
})

describe('a pinned question names every file, folder and command as the reply wrote it (#6150)', () => {
  const pinned = (written: string) => questionAtEnd(`Both are in.\n\n${written}`)
  const check = (rows: readonly (readonly [string, string])[]) => {
    const wrong = rows.flatMap(([written, question]) => {
      const got = pinned(written)
      return got === question ? [] : [{ written, question, got }]
    })
    expect(wrong).toEqual([])
  }

  test('marks that are part of a name stay, and so do marks around a part of the question', () => {
    check(
      [
        'Should I delete test-*.sh and build-*.sh?',
        'Should I delete *.ts and foo.*?',
        'Should I delete __init__.py?',
        'Should I delete __tests__/ and its files?',
        'Shall I run **/ship** now?',
        '__init__.py is empty, should I delete it?',
        '*.ts and foo.* are old, should I delete them?',
        '*.ts is old, should I delete it?',
        'Should I delete foo.* and bar.sh?',
        'Should I delete foo.* and bar.* now? And may I delete baz.* too?',
        'Are the foo.* Python files yours?',
        '*Are the foo.* Python files yours?*',
        '**Should I delete foo.** and bar.sh?**',
        '*foo.ts and bar.* are old, should I delete them?',
        'Should I delete a.* b.* c.* d.* e.* f.* g.* h.*?',
        '**Question:** shall I push?',
        '**a.ts** and **b.ts**?',
        '**a.ts** or **b.ts?**',
        'Shall I delete **a.ts**?',
        'Shall I delete **a.ts?**',
        '**Question:** **shall I push?**',
        '~~Shall~~ should I delete *~ files?',
        'Should I allow Bash(git:*) and Bash(gh:*)?',
      ].map(asked => [asked, asked] as const),
    )
  })

  test('a pair of marks around the whole question comes off, whatever stands in front of it or behind it', () => {
    check([
      ['**Shall I push?**', 'Shall I push?'],
      ['***Shall I push?***', 'Shall I push?'],
      ['**_Shall I push?_**', 'Shall I push?'],
      ['- **Shall I push?**', 'Shall I push?'],
      ['**Done.** **Shall I push?**', 'Shall I push?'],
      ['**Done.** `main` is green, shall I push?', '`main` is green, shall I push?'],
      ['**Done.** shall I push?', 'shall I push?'],
      ['__Done.__ shall I push?', 'shall I push?'],
      ['***Done.*** `main` is green, shall I push?', '`main` is green, shall I push?'],
      ['__Done.__ __shall I push?__', 'shall I push?'],
      ['**Done.** **`main` is green, shall I push?**', '`main` is green, shall I push?'],
      ['It is *green*. _Shall I push?_', 'Shall I push?'],
      ['_Shall I delete a_b.ts?_', 'Shall I delete a_b.ts?'],
      ['**(Shall I push?)**', '(Shall I push?)'],
      ['(Shall I push?)', '(Shall I push?)'],
      ['(**Shall I push?**)', '(**Shall I push?**)'],
      ['[Shall I push (to main)?]', '[Shall I push (to main)?]'],
      ['(It is green. Shall I push?)', 'Shall I push?'],
      ['**Shall I push?** It is green.', 'Shall I push?'],
      ['**_Shall_ I push?**', '_Shall_ I push?'],
      ['***Shall* I push?**', '*Shall* I push?'],
      ['**Shall I *push*?**', 'Shall I *push*?'],
      ['**Both are in. Shall I push?**', 'Shall I push?'],
      ['**`a.ts` is old, shall I delete it?**', '`a.ts` is old, shall I delete it?'],
      ['**[a_b](https://a.example/_b) is old, shall I delete it?**', '[a_b](https://a.example/_b) is old, shall I delete it?'],
      ['**Should I delete test-*.sh and build-*.sh?**', 'Should I delete test-*.sh and build-*.sh?'],
      ['*Should I delete test-*.sh and build-*.sh?*', 'Should I delete test-*.sh and build-*.sh?'],
      ['**Should I delete __init__.py?**', 'Should I delete __init__.py?'],
      ['__Should I delete __init__.py?__', 'Should I delete __init__.py?'],
      ['**Should I allow Bash(git:*)?**', 'Should I allow Bash(git:*)?'],
    ])
  })

  test('a mark that opens before the question and closes in a later sentence stays, since a name can open on one', () => {
    check([
      ['**Shall I push? It is green.**', '**Shall I push?'],
      ['_private.ts is unused, may I delete it? The reader is test_.', '_private.ts is unused, may I delete it?'],
    ])
  })

  test('a name that opens the question keeps its mark where the italics around it opened a sentence earlier', () => {
    for (const name of ['_private.ts', '*.ts', '*foo.ts']) {
      const mark = name[0]
      expect(pinned(`${mark}Both are in. ${name} is unused, may I delete it?${mark}`)).toContain(`${name} is unused, may I delete it?`)
    }
  })

  const MARKS = ['*', '**', '_', '__', '~', '~~', '-', '--']
  const NAMES = MARKS.flatMap(a => [`${a}ab.ts`, `ab${a}`, `ab${a}.ts`, `ab-${a}.ts`, `a${a}b.ts`, `ab.${a}`, `ab/${a}`, `${a}/ab.ts`, `${a}ab${a}/`, `${a}ab${a}.py`, `a${a}b${a}c`, ...MARKS.map(b => `${a}ab${b}.ts`)])
  const WRAPS = ['', '*', '**', '***', '_', '__', '**_']
  const ASKS: readonly ((one: string, other: string) => string)[] = [
    (one, other) => `Should I delete ${one} and ${other}?`,
    (one, other) => `${one} and ${other} are old, should I delete them?`,
    (one, other) => `Should ${one} go, or you want ${other}?`,
  ]

  test('no mark of a made up name is lost, wherever the name stands and whatever is around the question', () => {
    const wrong: unknown[] = []
    let alone = 0
    let followed = 0
    NAMES.forEach((name, i) => {
      for (const other of ['plain.ts', NAMES[(i + 7) % NAMES.length] as string])
        for (const ask of ASKS)
          for (const wrap of WRAPS)
            for (const more of ['', ' Say _yes_ or foo_ or bar*.']) {
              const question = ask(name, other)
              const written = `${wrap}${question}${[...wrap].reverse().join('')}`
              const got = pinned(written + more)
              if (more === '') alone++
              else if (got === null) continue
              else followed++
              if (got !== question && (wrap === '' || got === null || !got.includes(question) || !written.includes(got))) wrong.push({ written: written + more, got })
            }
    })
    expect(alone).toBe(NAMES.length * 2 * ASKS.length * WRAPS.length)
    expect(followed).toBeGreaterThan(alone * 0.9)
    expect({ wrong: wrong.length, first: wrong.slice(0, 5) }).toEqual({ wrong: 0, first: [] })
  })
})

const prompt = (promptId = 'p1') => JSON.stringify({ type: 'user', promptId, isOurs: false })
const wrote = (text: string, extra: Record<string, unknown> = {}) => JSON.stringify({ type: 'assistant', isSidechain: false, message: { content: [{ type: 'text', text }] }, ...extra })
const picker = (id: string, extra: Record<string, unknown> = {}) => JSON.stringify({ type: 'assistant', isSidechain: false, isAsking: true, callIds: ['msg_1', id], ...extra })
const answer = (id: string, promptId = 'p1', extra: Record<string, unknown> = {}) => JSON.stringify({ type: 'user', promptId, isOurs: false, resultOf: id, isError: false, ...extra })
const refusal = (id: string, denial = 'permission-rule', promptId = 'p1') => JSON.stringify({ type: 'user', promptId, isOurs: false, resultOf: id, isError: true, denial })
const asks = (id: string, question: string, options: { label: string; description?: string }[] = [], header = 'Rules') =>
  JSON.stringify({ type: 'assistant', isSidechain: false, message: { content: [{ type: 'tool_use', id, name: 'AskUserQuestion', input: { questions: [{ question, header, options, multiSelect: false }] } }] } })
const held = (promptId = 'p1') => JSON.stringify({ type: 'user', promptId, isOurs: false, isHook: true, isAsked: true })
const otherHold = (promptId = 'p1') => JSON.stringify({ type: 'user', promptId, isOurs: true, isHook: true })
const NONE: Asking = { isAsked: false, heldFor: null, saidAfterAsk: [], answeredSince: [], answeredAfterAsk: [], shown: 0, refused: 0, unanswered: 0 }
const ASKS = 'Nothing is saved yet.\n\nShall I save the three rules now?'
const ASKED = 'Shall I save the three rules now?'
const HELD: Asking = { ...NONE, isAsked: true, heldFor: ASKED }
const DECIDED = '**Decided for you**\n\n"Shall I save the three rules now?" Yes: all three are saved. Delete them in the routing page to undo it.'
const SAME_PICKER = 'Save the three rules now?\n\nNeeds you: it changes what callers hear Rules Save them Keep them off'
const OTHER_PICKER = 'Which issue should be worked next?\n\nNeeds you: which issue is worked next Next #12 #13'
const LINE = { does: 'nothing', letGo: { question: ASKED, by: 'line' } }
const PICKER = { does: 'nothing', letGo: { question: ASKED, by: 'picker' } }
const LIST = { does: 'nothing', letGo: { question: ASKED, by: 'list' } }

describe('askingIn', () => {
  test('a turn with no picker and no hold reads as nothing asked', () => {
    expect(askingIn([prompt(), wrote(ASKS)].join('\n'))).toEqual(NONE)
    expect(askingIn('')).toEqual(NONE)
  })

  test('a picker Dan answered after the last thing Claude wrote is read as answered since', () => {
    expect(askingIn([prompt(), wrote(ASKS), picker('a1'), answer('a1')].join('\n')).answeredSince).toEqual([''])
  })

  test('a picker answered before the last thing Claude wrote does not answer what came after it', () => {
    expect(askingIn([prompt(), picker('a1'), answer('a1'), wrote(ASKS)].join('\n')).answeredSince).toEqual([])
  })

  test('a picker a guard refused is counted as refused, and answers nothing', () => {
    expect(askingIn([prompt(), wrote(ASKS), picker('a1'), refusal('a1')].join('\n'))).toEqual({ ...NONE, refused: 1 })
  })

  test('a picker Dan closed himself was shown to him, so it is read as answered and never as refused', () => {
    expect(askingIn([prompt(), wrote(ASKS), picker('a1'), refusal('a1', 'user-rejected')].join('\n'))).toEqual({ ...NONE, shown: 1, answeredSince: [''] })
  })

  test('the hold already given for a question in the turn is read, with what Claude had last written when it was given', () => {
    expect(askingIn([prompt(), wrote(ASKS), held(), wrote('Still asking.')].join('\n'))).toEqual({ ...HELD, saidAfterAsk: ['Still asking.'] })
  })

  test('a picker that closed by itself while Dan was away, or came back with no answer, answered nothing (#6073)', () => {
    for (const how of [{ isAway: true }, { isEmpty: true }]) {
      expect(askingIn([prompt(), wrote(ASKS), picker('a1'), answer('a1', 'p1', how)].join('\n'))).toEqual({ ...NONE, unanswered: 1 })
      expect(askingIn([prompt(), wrote(ASKS), held(), picker('a2'), answer('a2', 'p1', how)].join('\n'))).toEqual({ ...HELD, unanswered: 1 })
    }
  })

  test('a picker result kept whole in the record is read for the same two things (#6073)', () => {
    const whole = (toolUseResult: object) => JSON.stringify({ type: 'user', promptId: 'p1', message: { content: [{ type: 'tool_result', tool_use_id: 'a1' }] }, toolUseResult })
    const turn = (toolUseResult: object) => askingIn([prompt(), wrote(ASKS), picker('a1'), whole(toolUseResult)].join('\n'))
    expect(turn({ answers: { [ASKED]: 'Yes' }, afkTimeoutMs: 60000 })).toEqual({ ...NONE, unanswered: 1 })
    expect(turn({ answers: {} })).toEqual({ ...NONE, unanswered: 1 })
    expect(turn({ questions: [{ question: ASKED, multiSelect: false }], answers: {} })).toEqual({ ...NONE, unanswered: 1 })
    expect(turn({ answers: { [ASKED]: 'Yes' } })).toEqual({ ...NONE, shown: 1, answeredSince: [''] })
    expect(turn({ answers: {}, response: 'save two of them' })).toEqual({ ...NONE, shown: 1, answeredSince: [''] })
  })

  test('a tick box picker Dan sent with nothing ticked is one he saw, in the record whole and as the reader prints it (#6073)', () => {
    const whole = (toolUseResult: object) => JSON.stringify({ type: 'user', promptId: 'p1', message: { content: [{ type: 'tool_result', tool_use_id: 'a1' }] }, toolUseResult })
    const turn = (result: string) => askingIn([prompt(), wrote(ASKS), picker('a1'), result].join('\n'))
    const SHOWN = { ...NONE, shown: 1, answeredSince: [''] }
    expect(turn(whole({ questions: [{ question: 'Which to drop?', multiSelect: true }], answers: {}, annotations: {} }))).toEqual(SHOWN)
    expect(turn(whole({ questions: [{ question: 'Which to drop?', multiSelect: true }, { question: 'And when?', multiSelect: false }], answers: {} }))).toEqual({ ...NONE, unanswered: 1 })
    expect(turn(whole({ questions: [{ question: 'Which to drop?', multiSelect: true }], answers: {}, afkTimeoutMs: 60000 }))).toEqual({ ...NONE, unanswered: 1 })
    expect(turn(answer('a1'))).toEqual(SHOWN)
  })

  test('an answer typed in his own words counts only when it is words, read the same way in both forms (#6073)', () => {
    const whole = (toolUseResult: object) => JSON.stringify({ type: 'user', promptId: 'p1', message: { content: [{ type: 'tool_result', tool_use_id: 'a1' }] }, toolUseResult })
    const turn = (toolUseResult: object) => askingIn([prompt(), wrote(ASKS), picker('a1'), whole(toolUseResult)].join('\n'))
    expect(turn({ answers: {}, response: '   ' })).toEqual({ ...NONE, unanswered: 1 })
    expect(turn({ answers: {}, response: ['save two of them'] })).toEqual({ ...NONE, unanswered: 1 })
    expect(turn({ answers: {}, response: ' save two of them' })).toEqual({ ...NONE, shown: 1, answeredSince: [''] })
  })

  test("the words of a picker shown after the hold are kept, its question, its header and the labels of its options, never what an option is described as, each on a line of its own (#6073)", () => {
    const call = asks('a2', 'Save the three rules now?\n\nNeeds you: it changes what callers hear', [{ label: 'Save them', description: 'All three go live' }, { label: 'Keep them off' }])
    const read = askingIn([prompt(), wrote(ASKS), held(), call, answer('a2')].join('\n'))
    expect(read.answeredAfterAsk).toEqual(['Save the three rules now?\n\nNeeds you: it changes what callers hear\nRules\nSave them\nKeep them off'])
    expect(read.answeredSince).toEqual(read.answeredAfterAsk)
    const closed = askingIn([prompt(), wrote(ASKS), held(), call, refusal('a2', 'user-rejected')].join('\n'))
    expect(closed.answeredAfterAsk).toEqual(read.answeredAfterAsk)
    expect(askingIn([prompt(), wrote(ASKS), held(), picker('a2'), answer('a2')].join('\n')).answeredAfterAsk).toEqual([''])
    expect(askingIn([prompt(), call, answer('a2'), wrote(ASKS), held()].join('\n')).answeredAfterAsk).toEqual([])
  })

  test("another hold of this mod's, or of another hook, is not the hold for a question", () => {
    expect(askingIn([prompt(), wrote(ASKS), otherHold()].join('\n')).isAsked).toBe(false)
  })

  test('a picker refused or answered after the hold is told from one before it', () => {
    expect(askingIn([prompt(), picker('a1'), refusal('a1'), wrote(ASKS), held(), picker('a2'), refusal('a2')].join('\n'))).toEqual({ ...HELD, refused: 2 })
    expect(askingIn([prompt(), wrote(ASKS), held(), picker('a2'), answer('a2')].join('\n'))).toMatchObject({ isAsked: true, answeredAfterAsk: [''], answeredSince: [''] })
  })

  test('a picker call kept whole in a record with words beside it is read as the reader marks one', () => {
    const whole = JSON.stringify({ type: 'assistant', isSidechain: false, message: { content: [{ type: 'text', text: ASKS }, { type: 'tool_use', id: 'a1', name: 'AskUserQuestion', input: {} }] } })
    expect(askingIn([prompt(), whole, answer('a1')].join('\n')).answeredSince).toEqual([''])
  })

  test("the turn before, a subagent's picker and a result of another tool are passed over", () => {
    const out = [prompt('p0'), wrote(ASKS), held('p0'), picker('a0'), refusal('a0', 'permission-rule', 'p0'), prompt('p1'), picker('s1', { isSidechain: true }), refusal('s1'), refusal('bash1'), wrote(ASKS)].join('\n')
    expect(askingIn(out)).toEqual(NONE)
  })
})

describe('questionEnd', () => {
  test('a reply that ends on a question, with no hold given yet, is held', () => {
    expect(questionEnd(ASKS, NONE, true)).toEqual({ does: 'hold', question: 'Shall I save the three rules now?' })
  })

  test('a reply that ends on a statement is left alone', () => {
    expect(questionEnd('All saved.', NONE, true)).toEqual({ does: 'nothing' })
    expect(questionEnd(null, NONE, true)).toEqual({ does: 'nothing' })
  })

  test('a question whose picker Dan answered after it was written is left alone', () => {
    expect(questionEnd(ASKS, { ...NONE, answeredSince: [''] }, true)).toEqual({ does: 'nothing' })
  })

  test('a last message the record does not hold yet came after every picker in it, so none of them answers it', () => {
    expect(questionEnd(ASKS, { ...NONE, answeredSince: [''] }, false)).toEqual({ does: 'hold', question: 'Shall I save the three rules now?' })
  })

  test('a turn already held that ends on a question again is never held again: the question is pinned, with no picker tried', () => {
    expect(questionEnd(ASKS, { ...HELD }, true)).toEqual({ does: 'pin', question: 'Shall I save the three rules now?' })
  })

  test('a turn already held that ends on another question has both pinned, the held one first', () => {
    expect(questionEnd('The rules are saved.\n\nShall I turn them on for the west team too?', { ...HELD }, true)).toEqual({
      does: 'pin',
      question: 'Shall I turn them on for the west team too?',
      held: ASKED,
    })
  })

  test('a turn already held pins the question it was held for at its end, whatever the reply ends on (#6073)', () => {
    for (const reply of ['I will wait for your answer on the three rules before I go on.', 'Reflection: nothing to add this turn.', 'The picker failed its input check, so the question above stands.'])
      expect(questionEnd(reply, { ...HELD, saidAfterAsk: [reply] }, true)).toEqual({ does: 'pin', question: ASKED })
    expect(questionEnd(null, HELD, true)).toEqual({ does: 'pin', question: ASKED })
  })

  test('a held turn whose reply lists the decision under "Decided for you", quoting the question word for word, pins nothing and says so (#6073)', () => {
    expect(questionEnd(DECIDED, { ...HELD, saidAfterAsk: [DECIDED] }, true)).toEqual(LIST)
    expect(questionEnd('All done.', { ...HELD, saidAfterAsk: [DECIDED, 'All done.'] }, true)).toEqual(LIST)
    expect(questionEnd(DECIDED, HELD, false)).toEqual(LIST)
    const listed = 'Decided for you:\n- Filed #12 at p3. Close it to undo.\n- **shall I  save the three rules now**: saved them. Delete them in the routing page to undo it.'
    expect(questionEnd(listed, { ...HELD, saidAfterAsk: [listed] }, true)).toEqual(LIST)
    const every = 'Decided for you:\n- Save the three rules: done. Delete them in the routing page to undo it.'
    expect(questionEnd(every, { ...HELD, saidAfterAsk: [every] }, true)).toEqual(LIST)
  })

  test('a short question is let go only by its own words: a list about the same work that shares some of them leaves it pinned (#6073)', () => {
    const pins = (question: string, reply: string) => expect(questionEnd(reply, { ...HELD, heldFor: question, saidAfterAsk: [reply] }, true)).toEqual({ does: 'pin', question })
    pins(ASKED, 'Decided for you:\n- Saved the three rules without asking. Delete them in the routing page to undo it.')
    pins('Do you want me to merge #6073 now or wait for the review?', '**Decided for you**\n- Filed #6090 from the #6073 review at p3: the reader drops a cut title.')
    pins('Should I merge the pull request now?', '**Decided for you**\n- Opened a pull request for the reader fix, as a draft.')
    pins('Should I merge it?', '**Decided for you**\n- Merged the reader branch. Revert the merge commit to undo.')
    const quoted = 'Merged.\n\n**Decided for you**\n- "Should I merge it?": merged it. Revert the merge commit to undo.'
    expect(questionEnd(quoted, { ...HELD, heldFor: 'Should I merge it?', saidAfterAsk: [quoted] }, true)).toEqual({ does: 'nothing', letGo: { question: 'Should I merge it?', by: 'list' } })
  })

  test('each thing listed under "Decided for you" is judged by itself, by whole words, at least four and half of a long question\'s (#6073)', () => {
    const FIXES = 'Do you want me to file and build both fixes in the tools repository: the retry for the nightly copy and the label on its alert?'
    const HELD_FIXES = { ...HELD, heldFor: FIXES }
    const pins = (reply: string) => expect(questionEnd(reply, { ...HELD_FIXES, saidAfterAsk: [reply] }, true)).toEqual({ does: 'pin', question: FIXES })
    pins('Reflection done.\n\n**Decided for you**\n- Filed #6101 at p3 in the hooks milestone: the reader stops early on a long record.')
    pins('Decided for you:\n- Fixed the typo in the README heading.')
    pins('**Decided for you**\n- Filed the retry as #12.\n- Changed the label of another alert.\n- Built the tools image again.\n- Copied the nightly report to the repository.')
    pins('**Decided for you**\n- Nothing.\n\n## Next\n\nI can file and build both fixes in the tools repository, the retry for the nightly copy and the label on its alert, when you say.')
    const named = '**Decided for you**\n- File and build both fixes in the tools repository (the retry for the nightly copy, the label on its alert): done as #12 and #13. Close both to undo.'
    expect(questionEnd(named, { ...HELD_FIXES, saidAfterAsk: [named] }, true)).toEqual({ does: 'nothing', letGo: { question: FIXES, by: 'list' } })
    const one = 'Decided for you:\n- Saved the rules page.'
    expect(questionEnd(one, { ...HELD, saidAfterAsk: [one] }, true)).toEqual({ does: 'pin', question: ASKED })
  })

  test('a "Decided for you" list that decides something else leaves the held question pinned (#6073)', () => {
    const other = '**Decided for you**\n\n- Filed issue #12 at p3 in the Backlog milestone. Close it to undo.'
    expect(questionEnd(other, { ...HELD, saidAfterAsk: [other] }, true)).toEqual({ does: 'pin', question: ASKED })
  })

  test('a "Decided for you" list in the reply the turn was held for lets nothing go, and the same list after the hold does (#6073)', () => {
    const listed = `${DECIDED}\n\n${ASKED}`
    const before = [prompt(), wrote(listed), held(), wrote('Reflection: nothing to add.')].join('\n')
    expect(questionAtStop(before, 'Reflection: nothing to add.')).toEqual({ does: 'pin', question: ASKED, promptId: 'p1' })
    const after = [prompt(), wrote(ASKS), held(), wrote(DECIDED), wrote('Reflection: nothing to add.')].join('\n')
    expect(questionAtStop(after, 'Reflection: nothing to add.')).toEqual({ ...LIST, promptId: 'p1' })
  })

  test('a held turn that says in the fixed line that it was no question for Dan pins nothing, and says which question it let go (#6073)', () => {
    const reply = `That was me thinking aloud about the rules.\n\n${NOT_FOR_DAN}`
    expect(questionEnd(reply, { ...HELD, saidAfterAsk: [reply] }, true)).toEqual(LINE)
    expect(questionEnd(`**${NOT_FOR_DAN}**`, { ...HELD, saidAfterAsk: [`**${NOT_FOR_DAN}**`] }, true)).toEqual(LINE)
    for (const written of ['That was me thinking aloud.\n\nNot a question for Dan', '- Not a question for Dan.', '1. not a question for Dan', '> * Not a question for Dan.'])
      expect(questionEnd(written, { ...HELD, saidAfterAsk: [written] }, true)).toEqual(LINE)
    const loose = 'It was not a question for Dan, really.'
    expect(questionEnd(loose, { ...HELD, saidAfterAsk: [loose] }, true)).toEqual({ does: 'pin', question: ASKED })
  })

  test('a held turn that says the fixed line and still ends on a question has that question pinned (#6073)', () => {
    const reply = `${NOT_FOR_DAN}\n\nShall I turn them on for the west team too?`
    expect(questionEnd(reply, { ...HELD, saidAfterAsk: [reply] }, true)).toEqual({
      does: 'pin',
      question: 'Shall I turn them on for the west team too?',
      letGo: { question: ASKED, by: 'line' },
    })
  })

  test('a picker that closed while Dan was away after the hold leaves the held question pinned (#6073)', () => {
    const reply = 'The picker closed with no answer, so the question above stands.'
    expect(questionEnd(reply, { ...HELD, unanswered: 1, saidAfterAsk: [reply] }, true)).toEqual({ does: 'pin', question: ASKED })
  })

  test('a hold known only from what the caller kept, with the question it kept, pins that question (#6073)', () => {
    expect(questionEnd('I will wait.', { ...NONE, isAsked: true, heldFor: ASKED }, true)).toEqual({ does: 'pin', question: ASKED })
    expect(questionEnd('I will wait.', { ...NONE, isAsked: true }, true)).toEqual({ does: 'nothing' })
  })

  test('held already, still asking, and a picker was refused in the turn: the question is pinned', () => {
    expect(questionEnd(ASKS, { ...HELD, refused: 1 }, true)).toEqual({ does: 'pin', question: 'Shall I save the three rules now?' })
  })

  test('a picker refused after the hold pins the question the turn was held for, even when the last reply only points back at it', () => {
    expect(questionEnd('The picker was refused, so the question above still stands.', { ...HELD, refused: 1 }, true)).toEqual({
      does: 'pin',
      question: 'Shall I save the three rules now?',
    })
  })

  test('a picker refused before the hold, with the reply no longer asking, pins nothing: the session took its own recommendation', () => {
    expect(questionEnd(DECIDED, { ...HELD, refused: 1 }, true)).toEqual(LIST)
  })

  test('a picker answered after the hold and before the last reply was written does not answer the question that reply ends on', () => {
    expect(questionEnd(ASKS, { ...HELD, answeredAfterAsk: [SAME_PICKER] }, true)).toEqual({ does: 'pin', question: 'Shall I save the three rules now?' })
  })

  test('a picker about the held question, answered or closed by Dan after the hold, pins nothing and says so (#6073)', () => {
    expect(questionEnd('That is settled.', { ...HELD, refused: 1, answeredAfterAsk: [SAME_PICKER] }, true)).toEqual(PICKER)
    expect(questionEnd('That is settled.', { ...HELD, answeredAfterAsk: [OTHER_PICKER, SAME_PICKER] }, true)).toEqual(PICKER)
    expect(questionEnd(ASKS, { ...HELD, refused: 1, answeredAfterAsk: [SAME_PICKER], answeredSince: [SAME_PICKER] }, true)).toEqual(PICKER)
  })

  test('a picker about the same work that shares some of a short question\'s words leaves it pinned, and one that quotes it lets it go (#6073)', () => {
    const MERGE = 'Should I merge the pull request now?'
    expect(questionEnd('Reviewed.', { ...HELD, heldFor: MERGE, answeredAfterAsk: ['Which pull request should be reviewed first? Review #12 #13'] }, true)).toEqual({ does: 'pin', question: MERGE })
    const NOW = 'Do you want me to merge #6073 now or wait for the review?'
    expect(questionEnd('Taken.', { ...HELD, heldFor: NOW, answeredAfterAsk: ['Round 3 of the #6073 review: which version should the builder take? Version Asked Bigger'] }, true)).toEqual({ does: 'pin', question: NOW })
    const IT = 'Should I merge it?'
    expect(questionEnd('Merged.', { ...HELD, heldFor: IT, answeredAfterAsk: ['Which branch should I merge? Branch Reader Count'] }, true)).toEqual({ does: 'pin', question: IT })
    expect(questionEnd('Merged.', { ...HELD, heldFor: IT, answeredAfterAsk: ['Should I merge it? Merge Merge Leave it'] }, true)).toEqual({ does: 'nothing', letGo: { question: IT, by: 'picker' } })
  })

  test('a picker about something else, answered after the hold, leaves the held question pinned (#6073)', () => {
    expect(questionEnd('The branch is rebased and the suite is green.', { ...HELD, answeredAfterAsk: [OTHER_PICKER] }, true)).toEqual({ does: 'pin', question: ASKED })
    expect(questionEnd('The branch is rebased and the suite is green.', { ...HELD, answeredAfterAsk: [''] }, true)).toEqual({ does: 'pin', question: ASKED })
    expect(questionEnd(ASKS, { ...HELD, answeredAfterAsk: [OTHER_PICKER], answeredSince: [OTHER_PICKER] }, true)).toEqual({ does: 'pin', question: ASKED })
  })

  test('before any hold, a picker Dan answered after the reply was written still passes it, whatever the picker asked', () => {
    expect(questionEnd(ASKS, { ...NONE, answeredSince: [OTHER_PICKER] }, true)).toEqual({ does: 'nothing' })
  })
})

describe('questionHold', () => {
  const words = questionHold('Shall I save the three rules now?')

  test('begins with its own mark, so the turn holding it is not held for a question twice', () => {
    expect(words.startsWith(`${QUESTION_MARK} `)).toBe(true)
  })

  test('says all three ways on, and that the question is pinned at the turn end otherwise (#6073)', () => {
    expect(words).toContain('"Decided for you"')
    expect(words).toMatch(/quoting the question word for word/)
    expect(words).not.toContain('in its own words')
    expect(words).toMatch(/how to reverse it/)
    expect(words).toMatch(/picker/)
    expect(words).toMatch(/reason that is true/)
    expect(words).toMatch(/Otherwise .*pinned on his steps card/)
  })

  test('gives a session held wrongly the fixed line word for word, last (#6073)', () => {
    expect(words.endsWith(`a line by itself: ${NOT_FOR_DAN}`)).toBe(true)
    expect(NOT_FOR_DAN).toBe('Not a question for Dan.')
    expect(words).not.toContain('end the turn without it')
  })

  test('stays short, since Dan reads it too, and cuts a long question down', () => {
    expect(words.trim().split(/\s+/).length).toBeLessThanOrEqual(80)
    const long = questionHold(`Shall I ${'save the rules and '.repeat(40)}go on?`)
    expect(long.length).toBeLessThan(words.length + 140)
    expect(long).toContain('...')
  })
})

describe('questionAtStop', () => {
  test('reads the last reply from the turn where the turn end hands none over, and names the prompt', () => {
    expect(questionAtStop([prompt(), wrote(ASKS)].join('\n'), null)).toEqual({ does: 'hold', question: 'Shall I save the three rules now?', promptId: 'p1' })
  })

  test('a last message the record does not hold yet is judged as written after every picker in it', () => {
    const out = [prompt(), wrote('Working.'), picker('a1'), answer('a1')].join('\n')
    expect(questionAtStop(out, ASKS).does).toBe('hold')
    expect(questionAtStop([prompt(), wrote(ASKS), picker('a1'), answer('a1')].join('\n'), ASKS).does).toBe('nothing')
  })

  test('a question whose picker closed while Dan was away, or came back empty, is held as one never asked in a picker (#6073)', () => {
    for (const how of [{ isAway: true }, { isEmpty: true }]) expect(questionAtStop([prompt(), wrote(ASKS), picker('a1'), answer('a1', 'p1', how)].join('\n'), ASKS).does).toBe('hold')
  })

  test('a held turn whose picker closed while Dan was away has its question pinned, as one a guard refused has (#6073)', () => {
    const back = 'The picker closed with no answer, so the question above stands.'
    for (const result of [answer('a2', 'p1', { isAway: true }), answer('a2', 'p1', { isEmpty: true }), refusal('a2')])
      expect(questionAtStop([prompt(), wrote(ASKS), held(), picker('a2'), result, wrote(back)].join('\n'), back)).toEqual({ does: 'pin', question: ASKED, promptId: 'p1' })
    expect(questionAtStop([prompt(), wrote(ASKS), held(), asks('a2', 'Save the three rules now?'), answer('a2'), wrote('That is settled.')].join('\n'), 'That is settled.')).toEqual({ ...PICKER, promptId: 'p1' })
    expect(questionAtStop([prompt(), wrote(ASKS), held(), asks('a2', 'Go ahead?', [{ label: 'Save the three rules' }, { label: 'Leave them' }]), answer('a2'), wrote('That is settled.')].join('\n'), 'That is settled.').does).toBe('nothing')
  })

  test('a held turn in which Dan answers or closes a picker about something else still has its question pinned (#6073)', () => {
    const done = 'The branch is rebased and the suite is green.'
    for (const result of [answer('b1'), refusal('b1', 'user-rejected')]) {
      expect(questionAtStop([prompt(), wrote(ASKS), held(), asks('b1', 'Which issue should be worked next?'), result, wrote(done)].join('\n'), done)).toEqual({ does: 'pin', question: ASKED, promptId: 'p1' })
      expect(questionAtStop([prompt(), wrote(ASKS), held(), picker('b1'), result, wrote(done)].join('\n'), done)).toEqual({ does: 'pin', question: ASKED, promptId: 'p1' })
    }
  })

  test('a short question is let go by the second question of a picker that is it, and by the hold\'s own showing of it quoted in the list (#6073)', () => {
    const asksMerge = 'The branch is green.\n\nMerge?'
    const two = JSON.stringify({
      type: 'assistant',
      isSidechain: false,
      message: {
        content: [
          {
            type: 'tool_use',
            id: 'b1',
            name: 'AskUserQuestion',
            input: { questions: [{ question: 'Which issue next?', header: 'Next', options: [{ label: '#12' }, { label: '#13' }] }, { question: 'Merge?', header: 'Branch', options: [{ label: 'Yes' }, { label: 'No' }] }] },
          },
        ],
      },
    })
    expect(questionAtStop([prompt(), wrote(asksMerge), held(), two, answer('b1'), wrote('Merged.')].join('\n'), 'Merged.')).toEqual({ does: 'nothing', letGo: { question: 'Merge?', by: 'picker' }, promptId: 'p1' })
    const other = asks('b1', 'Which branches should we merge?', [{ label: 'Reader' }, { label: 'Count' }], 'Merge')
    expect(questionAtStop([prompt(), wrote(asksMerge), held(), other, answer('b1'), wrote('Merged.')].join('\n'), 'Merged.')).toEqual({ does: 'pin', question: 'Merge?', promptId: 'p1' })
    const shown = questionHold('Merge?').split('("')[1]?.split('")')[0] ?? ''
    expect(shown).toBe('Merge?')
    const quoted = `Merged.\n\n**Decided for you**\n- "${shown}": merged it. Revert the merge commit to undo.`
    expect(questionAtStop([prompt(), wrote(asksMerge), held(), wrote(quoted)].join('\n'), quoted)).toEqual({ does: 'nothing', letGo: { question: 'Merge?', by: 'list' }, promptId: 'p1' })
    const used = 'Done.\n\n**Decided for you**\n- Filed #6090 to merge the two readers. Close it to undo.'
    expect(questionAtStop([prompt(), wrote(asksMerge), held(), wrote(used)].join('\n'), used)).toEqual({ does: 'pin', question: 'Merge?', promptId: 'p1' })
  })

  test('what an option of a picker is described as lets no question go (#6073)', () => {
    const asksPush = 'The branch is cut.\n\nShould I push the branch now?'
    const next = asks('b1', 'Which issue next?', [{ label: '#12', description: 'Cut a branch and push the first commit' }, { label: '#13' }], 'Next')
    expect(questionAtStop([prompt(), wrote(asksPush), held(), next, answer('b1'), wrote('Taken.')].join('\n'), 'Taken.')).toEqual({ does: 'pin', question: 'Should I push the branch now?', promptId: 'p1' })
    const same = asks('b1', 'Go on?', [{ label: 'Push the branch', description: 'It goes to the remote' }, { label: 'Wait' }], 'Next')
    expect(questionAtStop([prompt(), wrote(asksPush), held(), same, answer('b1'), wrote('Pushed.')].join('\n'), 'Pushed.').does).toBe('nothing')
  })

  test('a hold the record shows, with the reply before it not read, pins the question the caller kept (#6073)', () => {
    const wait = 'I will wait for your answer on the three rules before I go on.'
    const out = [prompt(), held(), wrote(wait)].join('\n')
    expect(questionAtStop(out, wait, id => (id === 'p1' ? { question: ASKED } : null))).toEqual({ does: 'pin', question: ASKED, promptId: 'p1' })
    expect(questionAtStop(out, wait)).toEqual({ does: 'nothing', promptId: 'p1' })
    expect(questionAtStop([prompt(), wrote('Nothing is saved yet.\n\nShall I turn them on for the west team too?'), held(), wrote(wait)].join('\n'), wait, () => ({ question: ASKED })).does).toBe('pin')
  })

  test('a turn the caller knows it already held is not held again, whatever its record shows, and its question is pinned', () => {
    const out = [prompt(), wrote(ASKS)].join('\n')
    expect(questionAtStop(out, null, id => (id === 'p1' ? { question: ASKED } : null)).does).toBe('pin')
    expect(questionAtStop(out, null, id => (id === 'p0' ? { question: ASKED } : null)).does).toBe('hold')
    expect(questionAtStop([prompt(), picker('a1'), refusal('a1'), wrote(ASKS)].join('\n'), null, () => ({ question: null }))).toEqual({ does: 'pin', question: 'Shall I save the three rules now?', promptId: 'p1' })
  })

  test('a hold the record never shows still pins the question the caller kept, where the reply ends on none (#6073)', () => {
    const out = [prompt(), wrote(ASKS), wrote('I will wait for your answer.')].join('\n')
    expect(questionAtStop(out, 'I will wait for your answer.', () => ({ question: ASKED }))).toEqual({ does: 'pin', question: ASKED, promptId: 'p1' })
    expect(questionAtStop([prompt(), wrote(ASKS), wrote(DECIDED)].join('\n'), DECIDED, () => ({ question: ASKED }))).toEqual({ ...LIST, promptId: 'p1' })
  })
})

describe('isAbout', () => {
  const PINNED = 'Can I list the files in `reports-inbox` once, using the "Harbor uploads" connection?'

  test('a picker that asks the pinned question, holding every word that tells it apart, is about it', () => {
    expect(isAbout(PINNED, 'List the files in reports-inbox once with the Harbor uploads connection?\n\nNeeds you: it reads a folder nothing has read before')).toBe(true)
  })

  test('the pinned question itself, asked again in a picker, is about it', () => {
    expect(isAbout(PINNED, PINNED)).toBe(true)
  })

  test('a picker about something else is not about it', () => {
    expect(isAbout(PINNED, 'Which issue should be worked next?\n\nNeeds you: which issue is worked next')).toBe(false)
  })

  test('a picker that shares half the words and asks another thing is not about it (#6073)', () => {
    expect(isAbout('Should I merge the pull request now?', 'Which pull request should be reviewed first?')).toBe(false)
    expect(isAbout(PINNED, 'Shall I delete the files in reports-inbox that the Harbor uploads connection left behind?')).toBe(false)
  })

  test('a question cut short on the card is still matched by the picker that asks it whole, its cut word left out', () => {
    expect(isAbout('Do you want me to file and build both fixes in the tools repository: the retry for the nigh...', 'File and build both fixes in the tools repository, the retry for the nightly copy and the label on its alert?')).toBe(true)
  })

  test('a pinned question with fewer than three words to tell it by is about no picker (#6073)', () => {
    expect(isAbout('Is it?', 'Is it the one?')).toBe(false)
    expect(isAbout('Shall I merge the branch?', 'Shall I merge the branch?')).toBe(false)
  })

  test('capitals and punctuation do not matter', () => {
    expect(isAbout('Shall I SAVE the three routing rules now?', 'save three routing rules: yes or no')).toBe(true)
  })
})

describe('the review of the whole branch (#6073)', () => {
  const HELD_Q = 'Shall I save the three rules now?'
  const heldAsking = (over: Partial<Asking> = {}): Asking => ({ isAsked: true, heldFor: HELD_Q, saidAfterAsk: [], answeredSince: [], answeredAfterAsk: [], shown: 0, refused: 0, unanswered: 0, ...over })

  test('a held turn that ends on another question pins both, the held one first', () => {
    expect(questionEnd('All three are written.\n\nShall I also tidy the README?', heldAsking(), true)).toEqual({ does: 'pin', question: 'Shall I also tidy the README?', held: HELD_Q })
  })

  test('a held turn that ends on the same question, the same words in order however it is opened, pins it once', () => {
    expect(questionEnd(`Still open.\n\n${HELD_Q}`, heldAsking(), true)).toEqual({ does: 'pin', question: HELD_Q })
    expect(questionEnd('Still open.\n\nDo you want me to save the **three rules** now?', heldAsking(), true)).toEqual({ does: 'pin', question: 'Do you want me to save the **three rules** now?' })
    expect(questionEnd('Still open.\n\nMerge?', heldAsking({ heldFor: 'Merge?' }), true)).toEqual({ does: 'pin', question: 'Merge?' })
  })

  test('a held turn that ends on the question about another name pins both, however alike the names (#6150)', () => {
    for (const [held, question] of [
      ['Should I delete __init__.py?', 'Should I delete init.py?'],
      ['Should I delete *.env?', 'Should I delete .env?'],
    ] as const)
      expect(questionEnd(`Still open.\n\n${question}`, heldAsking({ heldFor: held }), true)).toEqual({ does: 'pin', question, held })
  })

  test('a picker that words the held question without its marks still answers it (#6150)', () => {
    const answeredAfterAsk = ['Should I delete the old reader files now?']
    expect(questionEnd('It is done.', heldAsking({ heldFor: 'Should I delete the **old** `reader` _files_ now?', answeredAfterAsk }), true)).toEqual({
      does: 'nothing',
      letGo: { question: 'Should I delete the **old** `reader` _files_ now?', by: 'picker' },
    })
  })

  test('a held turn that ends on a question sharing words with the held one, or on the held one reworded, pins both, the held one first', () => {
    for (const [held, question] of [
      ['Shall I delete the old backups and rotate the keys?', 'Shall I rotate the keys now?'],
      ['Shall I rotate the keys now?', 'Shall I delete the old backups and rotate the keys?'],
      [HELD_Q, 'Shall I save the three rules now, or wait for the review?'],
    ] as const)
      expect(questionEnd(`Still open.\n\n${question}`, heldAsking({ heldFor: held }), true)).toEqual({ does: 'pin', question, held })
  })

  test('marks that close a question are left out before the text after it is read as an answer', () => {
    for (const asked of ['**Do you need to do anything?**', '__Do you need to do anything?__', '*Do you need to do anything?*', '_Do you need to do anything?_', '\'Do you need to do anything?\'', '\u2018Do you need to do anything?\u2019', '(Do you need to do anything?)'])
      for (const answer of ['No, nothing.', 'Not yet.', 'Because the key ran out.']) expect({ asked, answer, found: askAtEnd(`Both are in.\n\n${asked} ${answer}`) }).toEqual({ asked, answer, found: null })
  })

  test('a marked question followed by a recommendation, or by more that is no answer, is still one to hold', () => {
    for (const asked of ['**Which of the reports goes first?**', '__What is the better order?__', '_What is the better order?_', '\'What is the better order?\''])
      expect({ asked, kind: askAtEnd(`Both are in.\n\n${asked} I recommend the short one.`)?.kind }).toEqual({ asked, kind: 'then-more' })
    expect(askAtEnd('Both are in.\n\n**Do you want me to push?** No rush.')).toEqual({ question: 'Do you want me to push?', kind: 'then-more' })
  })

  test('a picker answered about the new question leaves the held one pinned, and one about the held one leaves the new one pinned', () => {
    const tidy = 'Shall I also tidy the README?\nTidy\nYes\nNo'
    expect(questionEnd('Done.\n\nShall I also tidy the README?', heldAsking({ answeredSince: [tidy], answeredAfterAsk: [tidy] }), true)).toEqual({
      does: 'pin',
      question: HELD_Q,
      letGo: { question: 'Shall I also tidy the README?', by: 'picker' },
    })
    const rules = 'Save the three rules now?\nRules\nSave them\nKeep them off'
    expect(questionEnd('Done.\n\nShall I also tidy the README?', heldAsking({ answeredAfterAsk: [rules] }), true)).toEqual({
      does: 'pin',
      question: 'Shall I also tidy the README?',
      letGo: { question: HELD_Q, by: 'picker' },
    })
  })

  test('the fixed line or a listed decision lets the held question go while the new one is still pinned', () => {
    expect(questionEnd(`${NOT_FOR_DAN}\n\nShall I also tidy the README?`, heldAsking(), true)).toEqual({ does: 'pin', question: 'Shall I also tidy the README?', letGo: { question: HELD_Q, by: 'line' } })
    const listed = `**Decided for you**\n- "${HELD_Q}": saved them. Delete the file to undo.\n\nShall I also tidy the README?`
    expect(questionEnd(listed, heldAsking(), true)).toEqual({ does: 'pin', question: 'Shall I also tidy the README?', letGo: { question: HELD_Q, by: 'list' } })
  })

  test('with no bullets, only the heading\'s own line or the first paragraph after a bare heading is the listed thing', () => {
    const nothing = 'Decided for you: nothing this turn.\n\nStill waiting on you: whether to save the three rules now, and filing both fixes.'
    expect(questionEnd(nothing, heldAsking(), true)).toEqual({ does: 'pin', question: HELD_Q })
    const first = '**Decided for you**\n\nSave the three rules now: done.\nDelete the file to undo.\n\nMore is in the log.'
    expect(questionEnd(first, heldAsking(), true)).toEqual({ does: 'nothing', letGo: { question: HELD_Q, by: 'list' } })
    const later = '**Decided for you**\n\nFiled the issue for the reader.\n\nI can save the three rules now if you say so.'
    expect(questionEnd(later, heldAsking(), true)).toEqual({ does: 'pin', question: HELD_Q })
    const own = 'Decided for you: save the three rules now, which is done. Delete the file to undo.\n\nNothing else.'
    expect(questionEnd(own, heldAsking(), true)).toEqual({ does: 'nothing', letGo: { question: HELD_Q, by: 'list' } })
    const bullets = 'Decided for you: two things.\n\n- Filed the issue.\n- Save the three rules now: done. Delete the file to undo.\n\nMore is in the log.'
    expect(questionEnd(bullets, heldAsking(), true)).toEqual({ does: 'nothing', letGo: { question: HELD_Q, by: 'list' } })
  })

  test('a picker whose text Dan could not read whole lets no held question go', () => {
    const tall = `${HELD_Q}\n${Array.from({ length: 80 }, (_, k) => `Line ${k} of what was found.`).join('\n')}`
    const input = { questions: [{ question: tall, header: 'Rules', options: [{ label: 'Save them' }, { label: 'Keep them off' }] }] }
    expect(askFault(input)).toBeDefined()
    const call = JSON.stringify({ type: 'assistant', isSidechain: false, message: { content: [{ type: 'tool_use', id: 'a9', name: 'AskUserQuestion', input }] } })
    const out = [prompt(), wrote(`Ready.\n\n${HELD_Q}`), held(), call, answer('a9'), wrote('Saved.')].join('\n')
    expect(askingIn(out).answeredAfterAsk).toEqual([''])
    expect(questionAtStop(out, 'Saved.')).toEqual({ does: 'pin', question: HELD_Q, promptId: 'p1' })
  })

  test('code in a fence is not an empty line: a question above a fenced block is not the last paragraph', () => {
    expect(askAtEnd('Why did it fail?\n\n```\nerror: the reader stopped\n```')).toBeNull()
    expect(askAtEnd('Shall I apply this?\n```\n- old\n+ new\n```')).toEqual({ question: 'Shall I apply this?', kind: 'ends' })
    expect(askAtEnd('The log is below.\n\n```\nwhy?\n```\n\nShall I apply the fix?')).toEqual({ question: 'Shall I apply the fix?', kind: 'ends' })
  })

  test('"e.g." and "i.e." end no sentence', () => {
    expect(askAtEnd('Can I delete the old rows, e.g. the ones from May? They are unused.')).toEqual({ question: 'Can I delete the old rows, e.g. the ones from May?', kind: 'then-more' })
    expect(askAtEnd('Should I keep the short form, i.e. the one line version? It reads faster.')).toEqual({ question: 'Should I keep the short form, i.e. the one line version?', kind: 'then-more' })
  })

  test('"No rush" and "Not urgent" answer nothing, and a real answer still does', () => {
    expect(askAtEnd('Do you want me to push? No rush.')).toEqual({ question: 'Do you want me to push?', kind: 'then-more' })
    expect(askAtEnd('Do you want me to push? Not urgent.')).toEqual({ question: 'Do you want me to push?', kind: 'then-more' })
    expect(askAtEnd('Do you want me to push? No worries either way.')).toEqual({ question: 'Do you want me to push?', kind: 'then-more' })
    expect(askAtEnd('Should I push? No, the tests fail.')).toBeNull()
    expect(askAtEnd('Should I push? No.')).toBeNull()
    expect(askAtEnd('Should I push? Yes: it is green.')).toBeNull()
    expect(askAtEnd('Should I push? Not yet, the suite is running.')).toBeNull()
    expect(askAtEnd('Should I push? No it is not ready.')).toBeNull()
    expect(askAtEnd('Should I push? Because the base moved, I will rebase first.')).toBeNull()
  })

  test('the last question mark outside quotation marks is the one judged', () => {
    expect(askAtEnd('Do you want me to rename it? The label would read "Delete all?".')).toEqual({ question: 'Do you want me to rename it?', kind: 'then-more' })
    expect(askAtEnd('The label would read "Delete all?".')).toBeNull()
    expect(askAtEnd('It asked \u201cDelete all?\u201d and I pressed no.')).toBeNull()
  })

  test('no pattern of the check does work that grows faster than the text', () => {
    const ask = (n: number): number => workOf(() => askAtEnd(`${'x]('.repeat(n)}\n\nShall I go on?`))
    expect(ask(4_000)).toBeLessThan(ask(2_000) * 3)
    const list = (n: number): number => workOf(() => questionEnd(`Done.${'\n'.repeat(n)}Nothing is listed.`, heldAsking(), true))
    expect(list(4_000)).toBeLessThan(list(2_000) * 3)
    const quoted = (n: number): number => workOf(() => askAtEnd(`Shall I go on?\n\n"${'?'.repeat(n)}`))
    expect(quoted(4_000)).toBeLessThan(quoted(2_000) * 3)
    for (const shape of ['[x](', '[x', '`a``', '**a*_', '- 1. ', 'https://a?', '\n \t', '](('])
      expect({ shape, isLinear: workOf(() => askAtEnd(`${shape.repeat(2_000)}\n\nShall I go on?${shape.repeat(2_000)}`)) < workOf(() => askAtEnd(`${shape.repeat(1_000)}\n\nShall I go on?${shape.repeat(1_000)}`)) * 3 }).toEqual({ shape, isLinear: true })
  })
})

describe('isAskedIn', () => {
  const FIXES = 'Do you want me to file and build both fixes in the tools repository: the retry for the nightly copy and the label on its alert?'

  test('a question with two telling words or more is asked where it is quoted word for word, with case, marks, quotation marks, spacing and its closing punctuation left out (#6073)', () => {
    expect(isAskedIn("Shall I merge Dan's branch?", 'Shall I merge Dan\u2019s branch: yes')).toBe(true)
    expect(isAskedIn('Shall I delete the old backups?', 'Shall I delete the **old backups**? Kept them.')).toBe(true)
    expect(isAskedIn('Shall I delete the old backups?', 'He chose: **"shall I   delete the old\nbackups"** and they are gone')).toBe(true)
    expect(isAskedIn('Shall I delete the old backups?', 'Kept the old backups for now')).toBe(false)
  })

  test('a question with one telling word or none is asked only where it stands as the question itself: with its question mark, at the start of a sentence, a quotation, a line or a listed thing (#6073)', () => {
    expect(isAskedIn('Should I merge it?', 'Should I merge it? Merge')).toBe(true)
    expect(isAskedIn('Should I merge it?', '"Should I merge it?": merged it. Revert the commit to undo.')).toBe(true)
    expect(isAskedIn('Should I merge it?', 'He chose: **"should I   merge it?"** and it is merged')).toBe(true)
    expect(isAskedIn('Want me to?', 'Want me to? Yes No')).toBe(true)
    expect(isAskedIn('Go ahead?', '> _Go ahead?_\nYes')).toBe(true)
    expect(isAskedIn('Which do you want, A or B?', 'Asked: \u201cWhich do you\nwant, A or B?\u201d Took A.')).toBe(true)
    expect(isAskedIn('Merge?', '**Merge?** Yes: merged. Revert the commit to undo.')).toBe(true)
    expect(isAskedIn('Merge?', 'You were asked "Merge?" and the answer taken was yes.')).toBe(true)
    expect(isAskedIn('Merge?', 'Decided:\n1. Merge? Yes, merged.')).toBe(true)
    expect(isAskedIn('Merge?', '2) Merge? Yes, merged.')).toBe(true)
    expect(isAskedIn('Merge?', '- Merge? Yes, merged.')).toBe(true)
    expect(isAskedIn('Merge?', 'The suite is green. Merge? Yes.')).toBe(true)
    expect(isAskedIn('Merge?', 'Which issue next?\nNext\n#12\n#13\nMerge?\nBranch\nYes\nNo')).toBe(true)
    expect(isAskedIn('**Merge?**', 'Merge? Yes')).toBe(true)
    expect(isAskedIn('Merge?', questionHold('Merge?'))).toBe(true)
    expect(isAskedIn('Merge?', 'The hold showed ("Merge?") and the answer taken was yes.')).toBe(true)
  })

  test('a short question is not quoted by words that only use its words (#6073)', () => {
    expect(isAskedIn('Merge?', 'Filed #6090 to merge the two readers. Close it to undo.')).toBe(false)
    expect(isAskedIn('Proceed?', 'Which issue should we proceed with next?')).toBe(false)
    expect(isAskedIn('Ready?', 'The branch is ready for review.')).toBe(false)
    expect(isAskedIn('Ready?', 'Are you ready? Yes No')).toBe(false)
    expect(isAskedIn('Want me to?', 'Left it, unless you want me to change it.')).toBe(false)
    expect(isAskedIn('Should I?', 'Which one should I take first?')).toBe(false)
    expect(isAskedIn('Is that OK?', 'Kept the old name, is that ok later')).toBe(false)
    expect(isAskedIn('Should I merge it?', 'He chose: **"should I merge it"** and it is merged')).toBe(false)
    expect(isAskedIn('Should I merge it?', 'Which branch should I merge?')).toBe(false)
    expect(isAskedIn('Merge?', 'Which issue next? Next #12 #13 Merge? Branch Yes No')).toBe(false)
    expect(isAskedIn('Merge?', 'Shall I rebase, merge? Yes')).toBe(false)
    expect(isAskedIn('Merge?', 'Squash-merge? Yes No')).toBe(false)
    expect(isAskedIn('Merge?', 'Its is_merge? flag is set')).toBe(false)
    expect(isAskedIn('Merge?', 'Do the "big" merge? Yes')).toBe(false)
    expect(isAskedIn('Merge?', 'Merge it? Yes')).toBe(false)
    expect(isAskedIn('Merge?', 'Merge')).toBe(false)
  })

  test('a question longer than the hold shows is quoted by the part of it the hold shows (#6073)', () => {
    const LONG = 'Do you want the nightly copy to retry three times before it alerts, or once, given that the second attempt has only ever worked when the first failed on a timeout, and that every other failure in the last ninety days came from a missing bucket, an expired credential or a full disk on the reporting host?'
    const shown = questionHold(LONG).split('("')[1]?.split('...")')[0] ?? ''
    expect(shown.length).toBeGreaterThan(100)
    expect(LONG.startsWith(shown)).toBe(true)
    expect(isAskedIn(LONG, `"${shown}...": once. Change the count in the job to undo it.`)).toBe(true)
    expect(isAskedIn(LONG, `"${shown.slice(0, 60)}...": once.`)).toBe(false)
    expect(isAskedIn(LONG, 'Retry the nightly copy once.')).toBe(false)
  })

  test('words of the question in another order, across a full stop, or inside a longer word are no quotation (#6073)', () => {
    expect(isAskedIn('Go ahead?', 'Which way to go? Ahead or back')).toBe(false)
    expect(isAskedIn('Should I merge it?', 'Should it merge? I think so')).toBe(false)
    expect(isAskedIn('Merge it?', 'Submerge it? Yes No')).toBe(false)
    expect(isAskedIn('Merge it?', 'Merge items? Yes No')).toBe(false)
    expect(isAskedIn('Shall I delete the backups?', 'Shall I delete the backupsets? Yes')).toBe(false)
    expect(isAskedIn('?', 'Anything at all?')).toBe(false)
  })

  test('a question with one telling word or none is asked only by its quotation (#6073)', () => {
    expect(isAskedIn('Shall I merge it?', 'Merge it? Yes No')).toBe(false)
    expect(isAskedIn('Should I push it?', 'Push the branch to the remote')).toBe(false)
  })

  test('a question with two to four telling words needs every one of them (#6073)', () => {
    expect(isAskedIn(ASKED, SAME_PICKER)).toBe(true)
    expect(isAskedIn(ASKED, 'Go ahead? Save the three rules Leave them')).toBe(true)
    expect(isAskedIn('Should I merge the pull request now?', 'Merge the pull request? Yes No')).toBe(true)
    expect(isAskedIn('Should I merge the pull request now?', 'Which pull request should be reviewed first?')).toBe(false)
    expect(isAskedIn('Do you want me to merge #6073 now or wait for the review?', 'Filed #6090 from the #6073 review at p3: the reader drops a cut title.')).toBe(false)
    expect(isAskedIn(ASKED, 'Which rules page should open first?')).toBe(false)
    expect(isAskedIn(ASKED, 'Saved the three rules')).toBe(false)
    expect(isAskedIn(ASKED, OTHER_PICKER)).toBe(false)
    expect(isAskedIn(ASKED, '')).toBe(false)
  })

  test('a longer question needs at least four of its telling words and at least half of them (#6073)', () => {
    expect(isAskedIn(FIXES, 'File and build both fixes in the tools repository')).toBe(true)
    expect(isAskedIn(FIXES, 'File and build the fixes for the tools')).toBe(false)
    expect(isAskedIn(FIXES, 'Filed the retry and the label')).toBe(false)
    expect(isAskedIn('Shall I archive the nightly report folder today?', 'Archive the nightly report folder')).toBe(true)
    expect(isAskedIn('Shall I archive the nightly report folder today?', 'Archive the nightly report')).toBe(false)
  })
})

describe('isSameQuestion: the question Dan answered, told apart from every other (#6073)', () => {
  test('the same words, in bold or opened another way, are the same question', () => {
    for (const again of ['Should I merge the pull request now?', 'should I **merge** the pull request now ?', 'Do you want me to merge the pull request now?', 'So, shall I merge the pull request now?', 'Would you like me to merge the pull request now?'])
      expect({ again, same: isSameQuestion('Should I merge the pull request now?', again) }).toEqual({ again, same: true })
  })

  test('a question that differs in any other word, in the order of its words, or in who acts, is another', () => {
    for (const [answered, other] of [
      ['Should I merge the pull request now?', 'Should I delete the branch now?'],
      ['Should I merge the pull request now?', 'Should I merge the pull request now and delete the branch?'],
      ['Should I merge pull request 12 now?', 'Should I merge pull request 13 now?'],
      ['Should I merge https://github.example/pull/12?', 'Should I merge https://github.example/pull/13?'],
      ['Should I merge [the fix](https://github.example/pull/12)?', 'Should I merge [the fix](https://github.example/pull/13)?'],
      ['Should I delete __init__.py?', 'Should I delete init.py?'],
      ['Should I delete __init__?', 'Should I delete init?'],
      ['Should I delete *.env?', 'Should I delete .env?'],
      ['Should I delete *test*?', 'Should I delete test?'],
      ['Should I delete a_b.ts?', 'Should I delete ab.ts?'],
      ['Should I delete **/old and docs/**?', 'Should I delete /old and docs/?'],
      ['Should I delete **old**.ts?', 'Should I delete old.ts?'],
      ['Should I run `rm **old** new`?', 'Should I run `rm old new`?'],
      ['Should I delete files > 5 MB?', 'Should I delete files 5 MB?'],
      ['Should I merge https://a.example/x_y?', 'Should I merge https://a.example/xy?'],
      ['Should I turn the nightly copy on?', 'Should I turn the nightly copy off?'],
      ['Should I merge main into the branch?', 'Should I merge the branch into main?'],
      ['Should I merge the pull request now?', 'Would you merge the pull request now?'],
      ['Should I merge the pull request now?', 'When should I merge the pull request now?'],
      ['Merge?', 'Ready?'],
    ] as const)
      expect({ other, same: isSameQuestion(answered, other) }).toEqual({ other, same: false })
  })
})

describe('answeredIn', () => {
  test('names each question of a picker that Dan gave an answer to', () => {
    expect(answeredIn({ questions: [{ question: 'Save the rules?' }, { question: 'Turn them on?' }], answers: { 'Save the rules?': 'Yes', 'Turn them on?': '' } })).toEqual(['Save the rules?'])
  })

  test('an answer of several choices counts, and one of none does not', () => {
    expect(answeredIn({ answers: { 'Which teams?': ['west', 'north'], 'Which days?': [] } })).toEqual(['Which teams?'])
  })

  test('a picker that closed by itself while Dan was away answered nothing, whatever it holds', () => {
    expect(answeredIn({ answers: { 'Save the rules?': 'Yes' }, afkTimeoutMs: 60000 })).toEqual([])
  })

  test('a result with no answers in it, or that is no record at all, answered nothing', () => {
    expect(answeredIn({ questions: [{ question: 'Save the rules?' }] })).toEqual([])
    expect(answeredIn('Dan chose the first.')).toEqual([])
    expect(answeredIn(null)).toEqual([])
    expect(answeredIn(undefined)).toEqual([])
  })
})
