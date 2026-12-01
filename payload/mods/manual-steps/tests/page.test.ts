import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { isStepsPage, signsOf } from '../hooks/page.ts'
import type { PageSigns } from '../hooks/page.ts'
import { COUNTED_PAGES } from './page-counts.ts'
import type { Judged } from './page-counts.ts'

// #1811: a page Claude publishes is judged by what it holds, since a mod cannot add a marker to the
// built in Artifact publish and a model judge would cost money on every turn. The pages here are
// shaped after the real ones measured on 2026-10-27 (docs/mods-design.md "Manual steps"): the page of
// checks for Dan held ticks, Copy buttons and numbered steps that open and click, while every report
// held numbered facts and none of the three.

const html = (body: string) => `<!doctype html><html><head><title>t</title><style>li{color:red}</style></head><body>${body}</body></html>`
const signs = (some: Partial<PageSigns>): PageSigns => ({ ticks: 0, copies: 0, actions: 0, numbered: 0, commands: 0, ...some })

describe('signsOf', () => {
  test('counts ticks, Copy buttons and list items that tell a person what to do at a screen', () => {
    const page = html(`
      <ol>
        <li>Open the <b>Regal</b> journey.</li>
        <li><strong>Click</strong> the No exit of node 3.</li>
        <li>The journey has 14 nodes.</li>
      </ol>
      <label><input type="checkbox" class="check"> Done</label>
      <code>Marcia call?</code><button class="cp" data-copy="Marcia call?">Copy</button>
      <script>navigator.clipboard.writeText(x); var s = '<li>Click here</li>'</script>`)
    expect(signsOf(page)).toEqual({ ticks: 1, copies: 2, actions: 2, numbered: 3, commands: 0 })
  })

  test('a step numbered in its own words ("Step 2: Paste ...") still counts as one to do', () => {
    expect(signsOf(html('<ol><li><b>Step 2:</b> Paste the token.</li><li>Step 3. Press Save.</li></ol>')).actions).toBe(2)
  })

  test('a Markdown page counts its numbered steps and its task boxes', () => {
    const md = '# Changes\n\n1. Open Regal and find the journey.\n2. **Click** the node.\n3. The node is the third one.\n\n- [ ] journey 1\n- [x] journey 2\n'
    expect(signsOf(md)).toEqual({ ticks: 2, copies: 0, actions: 2, numbered: 3, commands: 0 })
    // A bulleted list of things to do counts as an HTML <ul> does.
    expect(signsOf('- Open Regal.\n- Click **Save**.\n').actions).toBe(2)
  })

  test('counts the items of a numbered list, and not those of a bulleted list', () => {
    expect(signsOf(html('<ol><li>One.</li><li>Two.</li></ol><ul><li>Three.</li></ul>')).numbered).toBe(2)
    expect(signsOf('1. One.\n2) Two.\n- Three.\n* Four.\n').numbered).toBe(2)
  })

  test('an item of a bulleted list inside a numbered list is not a numbered item', () => {
    expect(signsOf(html('<ol><li>One.<ul><li>Aside.</li><li>Aside.</li></ul></li><li>Two.</li></ol>')).numbered).toBe(2)
  })

  test('a numbered list written in a script is not counted', () => {
    expect(signsOf(html('<p>Nothing.</p><script>var s = "<ol><li>Set it.</li></ol>"</script>'))).toEqual(signs({}))
  })

  test('counts a list item that opens with a command word outside the action list', () => {
    const page = html('<ul><li>Set the timeout to 30.</li><li><b>Check</b> the box beside it.</li><li>The value is saved at once.</li></ul>')
    expect(signsOf(page)).toEqual(signs({ commands: 2 }))
    expect(signsOf('1. Restart the app.\n2. The app reads the setting when it starts.\n')).toEqual(signs({ numbered: 2, commands: 1 }))
  })

  test('a command word counts past the numbering an item carries in its own words', () => {
    expect(signsOf(html('<ul><li>1) Click Save.</li><li>Step 2: Set the flag.</li><li>3. Settings are kept.</li></ul>'))).toEqual(signs({ commands: 2 }))
  })

  test('an item counted as an action is not counted again as a command', () => {
    expect(signsOf(html('<ol><li>Open Settings.</li></ol>'))).toEqual(signs({ actions: 1, numbered: 1 }))
  })

  test('a word that only begins with a command word is not one', () => {
    expect(signsOf(html('<ul><li>Settings are kept.</li><li>Checkout is slow.</li><li>Runtime was 4 hours.</li></ul>')).commands).toBe(0)
  })
})

describe('isStepsPage', () => {
  test('a page of steps for Dan, as measured: the 2026-10 page of live checks and the Regal journey edits page', () => {
    // The live checks page, as signsOf read it: 14 ticks, 8 Copy signs, 6 things to do at a screen.
    expect(isStepsPage(signs({ ticks: 14, copies: 8, actions: 6 }))).toBe(true)
    // The Regal edits page built from its skill's own fixture: ticks and Copy buttons, its steps
    // written as sentences, so only one leads with an action.
    expect(isStepsPage(signs({ ticks: 2, copies: 10, actions: 1 }))).toBe(true)
  })

  test('two list items that each begin with a thing to do at a screen make a page of steps on their own', () => {
    expect(isStepsPage(signsOf(html('<ul><li>Open Settings.</li><li>Turn on <b>Remote control</b>.</li></ul>')))).toBe(true)
  })

  test('a report Dan only reads is not a page of steps: numbered facts, no ticks, no Copy', () => {
    const report = html(`
      <h1>Overnight report</h1>
      <ol><li>Merged #812, the band fix.</li><li>#813 is waiting on CI.</li><li>The run took 4 hours.</li></ol>`)
    expect(isStepsPage(signsOf(report))).toBe(false)
  })

  // A word is read alone, so a fact whose first word is also a command cannot be told from one.
  test('a known limit: a numbered fact whose first word is also a command word ("Run time was ...") makes its report a page of steps', () => {
    const report = html('<ol><li>Merged #812, the band fix.</li><li>#813 is waiting on CI.</li><li>Run time was 4 hours.</li></ol>')
    expect(isStepsPage(signsOf(report))).toBe(true)
  })

  test('one sign alone is not enough: a design mock with a checkbox, a page with one Copy, or a bulleted list with one thing to do', () => {
    expect(isStepsPage(signsOf(html('<form><label><input type="checkbox"> Remember me</label></form>')))).toBe(false)
    expect(isStepsPage(signsOf(html('<p>The command:</p><code>ls</code><button>Copy</button>')))).toBe(false)
    expect(isStepsPage(signsOf(html('<ul><li>Open the PR when CI is green.</li><li>The tests pass.</li></ul>')))).toBe(false)
  })

  test('a numbered list with an item that opens with a command word is a page of steps', () => {
    expect(isStepsPage(signsOf(html('<ol><li>Set the timeout to 30.</li><li>The default is 10.</li></ol>')))).toBe(true)
    expect(isStepsPage(signsOf(html('<ol><li>Open the PR when CI is green.</li><li>The tests pass.</li></ol>')))).toBe(true)
    expect(isStepsPage(signsOf('1. Restart the app.\n2. The app reads the setting when it starts.\n'))).toBe(true)
  })

  test('a bulleted list with command words is not a page of steps, however many it holds', () => {
    expect(isStepsPage(signsOf(html('<ul><li>Set the timeout.</li><li>Check the box.</li><li>Restart the app.</li></ul>')))).toBe(false)
  })
})

// #1824: the rule judged on the signs counted on real published pages, the bar Dan set for widening
// it: no report called steps on either MacBook, and no page the earlier rule caught lost.
describe('isStepsPage on the pages counted on both MacBooks', () => {
  const caught = (mac: 'work' | 'personal', judged: Judged) => {
    const pages = COUNTED_PAGES.filter(p => p[0] === mac && p[2] === judged)
    const steps = pages.filter(([, , , , ticks, copies, actions, numbered, commands]) => isStepsPage({ ticks, copies, actions, numbered, commands }))
    return `${steps.length} of ${pages.length}`
  }

  test('the counts hold the earlier rule\'s own answer for every page, so they are the signs it read', () => {
    const disagree = COUNTED_PAGES.filter(([, , , caughtBefore, ticks, copies, actions]) => {
      const earlier = actions >= 2 || [ticks, copies, actions].filter(n => n > 0).length >= 2
      return earlier !== (caughtBefore === 1)
    })
    expect(disagree.map(p => `${p[0]} ${p[1]}`)).toEqual([])
  })

  test('no report is called a page of steps on either MacBook', () => {
    expect([caught('work', 'report'), caught('personal', 'report')]).toEqual(['0 of 50', '0 of 36'])
  })

  test('every page the earlier rule caught is still caught', () => {
    const lost = COUNTED_PAGES.filter(([, , , caughtBefore, ticks, copies, actions, numbered, commands]) => caughtBefore === 1 && !isStepsPage({ ticks, copies, actions, numbered, commands }))
    expect(lost.map(p => `${p[0]} ${p[1]}`)).toEqual([])
  })

  test('19 of the work MacBook\'s 33 pages of steps are caught, where the earlier rule caught 8', () => {
    expect(COUNTED_PAGES.filter(p => p[0] === 'work' && p[2] === 'steps' && p[3] === 1).length).toBe(8)
    expect([caught('work', 'steps'), caught('personal', 'steps')]).toEqual(['19 of 33', '1 of 1'])
  })

  test('of the borderline pages, none on the work MacBook and one on the personal MacBook is called steps', () => {
    expect([caught('work', 'borderline'), caught('personal', 'borderline')]).toEqual(['0 of 21', '1 of 3'])
  })
})
