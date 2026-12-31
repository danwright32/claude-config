import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { apartFromTyped, goesOnAt, IMPERATIVE, imperatives, onCard, typedCommands, withoutAsides } from '../hooks/typed.ts'
import { waitingPhrase } from '../hooks/waiting.ts'
import type { StepsCard } from '../types/index.d.ts'
import * as before from './typed-main.ts'
import { HELD, PASSED, REPLIES, type Reply } from './typed-replies.ts'
import { REPLIES_2, type Reply2 } from './typed-replies-2.ts'
import { REPLIES_3 } from './typed-replies-3.ts'
import { workOf } from './regex-work.ts'

// #3652: a slash command Dan has to type himself, handed over in a reply, is a manual step like any
// other, and the card is what keeps it in front of him. Only a command HANDED to him counts: one
// named, explained, offered as an option or run by Claude passes (measured, docs/mods-design.md
// "Manual steps").

describe('typedCommands', () => {
  test('the 2026-11-25 hand off: start it, with the brief in a code block', () => {
    const said = 'Your next move after those is to start `/plan-council` with this brief:\n\n```\n/plan-council Plan the import\n```'
    expect(typedCommands(said)).toEqual(['/plan-council'])
  })

  test('a code block that opens with a slash command is a command to type', () => {
    expect(typedCommands('Paste this:\n\n```\n/goal clear\n```')).toEqual(['/goal'])
    expect(typedCommands('```text\n/loop 5m /next-issue\n```')).toEqual(['/loop'])
  })

  test('an imperative to type, run, start or paste a slash command, leading its sentence or line', () => {
    expect(typedCommands('Type `/reload-plugins` and press Return.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Next, run `/sync-config` on the work MacBook.')).toEqual(['/sync-config'])
    expect(typedCommands('1. Start **/plan-lite** with the brief below')).toEqual(['/plan-lite'])
    expect(typedCommands('Your next step is `/plan-council`.')).toEqual(['/plan-council'])
  })

  // The shapes the 30 days to 2026-11-25 handed Dan a command in, each worded afresh here.
  test('after a label, behind please or so, as "to do this, type", or said of Dan in the sentence', () => {
    expect(typedCommands('**One thing only you can do:** type `/reload-plugins`. The old mods are still loaded.')).toEqual(['/reload-plugins'])
    expect(typedCommands('**Please type `/compact` now.** The session is near its limit.')).toEqual(['/compact'])
    expect(typedCommands('The old area check is still loaded, so run `/reload-plugins` when you get a moment.')).toEqual(['/reload-plugins'])
    expect(typedCommands('To clear the goal, type `/goal clear`; I cannot run that myself.')).toEqual(['/goal'])
    expect(typedCommands('**To use the new picker here,** run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('This session keeps the old copies until you run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Reloading it needs you to type `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Remember to type /reload-plugins in any open session.')).toEqual(['/reload-plugins'])
  })

  test('a command offered beside another way, or as what it would do, passes', () => {
    expect(typedCommands('You can type /compact, or start a fresh session from the note.')).toEqual([])
    expect(typedCommands('Typing `/compact` would shrink it.')).toEqual([])
    expect(typedCommands('Once it installs I will ask you to run `/reload-plugins` and look at it with me.')).toEqual([])
    expect(typedCommands('After a pull it now tells you to run `/reload-plugins`.')).toEqual([])
  })

  test('a command named, explained or offered passes', () => {
    expect(typedCommands('`/plan-council` runs a whole panel; `/plan-lite` is lighter.')).toEqual([])
    expect(typedCommands('If you want a fuller plan, you could start `/plan-council` later.')).toEqual([])
    expect(typedCommands('Want me to start `/plan-lite` instead?')).toEqual([])
    expect(typedCommands('Run `/plan-council` if the scope grows.')).toEqual([])
    expect(typedCommands('Whenever you like, type `/goal clear`.')).toEqual([])
  })

  test('a command Claude runs itself, or ran, passes', () => {
    expect(typedCommands("I'll run `/next-issue` once this merges.")).toEqual([])
    expect(typedCommands('I ran `/sync-config` and it pulled two files.')).toEqual([])
    expect(typedCommands('Running `/next-issue` now.')).toEqual([])
  })

  test('a path is not a command, in a code block or after run', () => {
    expect(typedCommands('```\n/Volumes/Backup/file.txt\n```')).toEqual([])
    expect(typedCommands('```\n/tmp/build.log\n```')).toEqual([])
    expect(typedCommands('Run `/usr/bin/true` to check.')).toEqual([])
    // Lower case only: a folder named after a verb is not a command (lessons review, fb7e67d).
    expect(typedCommands('Use `/Applications` for the copy.')).toEqual([])
    expect(typedCommands('Type `/Library` into the Go to Folder box.')).toEqual([])
  })

  test('a command quoted on its line passes', () => {
    expect(typedCommands('The rule says "type `/goal clear`" when the goal is done.')).toEqual([])
  })
})

// The independent review of pull request 3677 ran these against the recogniser as first built. The
// two lists are held together: a fix for one must not bring the other back.

// Hand overs that passed unheld, each a step for Dan. With a card of other steps pinned, each is the
// forgotten step of #3652.
const MISSES: readonly [string, string, string][] = [
  ['H2', "When you're ready, start `/plan-council` with this brief:", '/plan-council'],
  ['M1', 'I merged the fix, so run `/reload-plugins` to load it.', '/reload-plugins'],
  ['M2', 'The old copy will stay loaded until you run `/reload-plugins`.', '/reload-plugins'],
  ['M3', 'Type `/reload-plugins`, then tell me if the card shows the new text.', '/reload-plugins'],
  ['M4', '**One thing I need from you:** type `/reload-plugins`.', '/reload-plugins'],
  ['M5', 'Type **`/compact`** now.', '/compact'],
  ['M6', 'Just type `/reload-plugins`.', '/reload-plugins'],
  ['M7', 'After those two, start `/plan-council` with the brief below.', '/plan-council'],
  ['M8', 'Open a new session and run `/plan-council` there.', '/plan-council'],
  ['M9', 'You should now run `/reload-plugins`.', '/reload-plugins'],
  ['M10', 'Your next move: `/plan-council`.', '/plan-council'],
  ['M11', 'I cannot clear it myself; you have to type `/goal clear`.', '/goal'],
  ['M12', 'Start `/plan-council` with this brief (it might take ten minutes).', '/plan-council'],
  ['M13', 'Next is yours: paste the brief below into `/plan-council`.', '/plan-council'],
  ['M14', 'The next move is yours: start planning with `/plan-council`, using the brief below.', '/plan-council'],
  ['M15', 'Type /mcp__github__review to start it.', '/mcp__github__review'],
  ['M16', 'Your next move after those is to begin `/plan-council`.', '/plan-council'],
]

// Replies that were held and hand Dan nothing: the global rule file's own lines quoted, file text and
// a block quote shown, the session's own plan, an example, a command already typed, and a one word
// route or path.
const FALSE_ALARMS: readonly [string, string][] = [
  ['F1', '- **Run `/no-ai-tells` on anything other people will read before it is posted or sent:** PR and issue comments.'],
  ['F2', 'To run SQL or migrations, use the `/db-apply` skill instead of handing SQL to the user.'],
  ['F3', 'Use `/tmp` for the copy.'],
  ['F4', 'The endpoint to probe is:\n\n```\n/health\n```'],
  ['F5', 'You typed this a minute ago:\n\n```\n/compact\n```'],
  ['F6', '- Type `/reload-plugins` and press Return. (an example the check holds)'],
  ['F7', '> The mod is stale. Run `/reload-plugins`.'],
  ['F8', 'Enter `/admin` after the domain to reach the dashboard.'],
  ['F9', 'Plan:\n1. Run `/code-review` on the diff.\n2. Fix what it finds.'],
  ['F11', 'Here is the skill text:\n\n```\nRun `/sync-config` after each pull.\n```'],
  ['F13', 'Start `/login` and watch the redirect.'],
]

describe('typedCommands, the review of pull request 3677', () => {
  for (const [id, said, command] of MISSES) {
    test(`${id} is a hand over and is held: ${said}`, () => {
      expect(typedCommands(said)).toEqual([command])
    })
  }
  for (const [id, said] of FALSE_ALARMS) {
    test(`${id} hands Dan nothing and passes: ${said.replace(/\n+/g, ' / ')}`, () => {
      expect(typedCommands(said)).toEqual([])
    })
  }

  test('a rule that lets a false alarm pass does not let the hand over beside it pass', () => {
    // A standing rule passes on its general word, never on "every" or "any" alone.
    expect(typedCommands('Run `/reload-plugins` in every open session.')).toEqual(['/reload-plugins'])
    // A route passes on what its sentence says of it, never on its name: `/login` is a command too.
    expect(typedCommands('Type `/login` to sign in again.')).toEqual(['/login'])
    expect(typedCommands('Start `/login` now.')).toEqual(['/login'])
    // A list is the session's own plan when the line that introduces it says so, never by being a list.
    expect(typedCommands('Two steps for you:\n1. Run `/reload-plugins`.\n2. Tell me what the card shows.')).toEqual(['/reload-plugins'])
    expect(typedCommands('What I will do next:\n1. Run `/code-review` on the diff.')).toEqual([])
    // A block quote and file text shown in a code block are passed over; the words around them are not.
    expect(typedCommands('> The mod is stale.\n\nRun `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('The skill text:\n\n```\nRun `/sync-config` after each pull.\n```\n\nType `/reload-plugins` to load it.')).toEqual(['/reload-plugins'])
    // A skill named is the session's to run; the same command handed over is Dan's.
    expect(typedCommands('Run the `/db-apply` skill for the migration.')).toEqual([])
    expect(typedCommands('Run `/sync-config` on the work MacBook.')).toEqual(['/sync-config'])
    // What follows "then" is another thing, so its "if" does not make the command an offer; an "if"
    // on the command itself still does.
    expect(typedCommands('Run `/plan-council` if the scope grows, then tell me.')).toEqual([])
    // Said of a later, conditional need, it is still no step now.
    expect(typedCommands("I'll tell you when you need to run `/reload-plugins`.")).toEqual([])
    expect(typedCommands("I'll remember to run `/sync-config` after the merge.")).toEqual([])
  })

  test('"use" after "your next step is to" hands a command over, and a system folder is no command', () => {
    expect(typedCommands('Your next step is to use `/plan-council`.')).toEqual(['/plan-council'])
    expect(typedCommands('Your next step is to use `/tmp`')).toEqual([])
    expect(typedCommands('Your next step is to use `/tmp` for the copy.')).toEqual([])
    expect(typedCommands('Your next move is to begin `/plan-council`.')).toEqual(['/plan-council'])
    // "use" leading a sentence still names a skill or a folder, and is not read.
    expect(typedCommands('Use `/plan-council` for a change this size.')).toEqual([])
  })
  test('as built today, a project folder of one word after "your next step is to use" is held as a command', () => {
    expect(typedCommands('Your next step is to use `/dist` for the copy.')).toEqual(['/dist'])
  })
})

// #3865. The rules added since only add a hold, so every wording here that the check held before
// #3865 is held: a word near the command ("tomorrow", "or", "found", "what I will do") is never read
// as a reason to pass, since it may be said of something else. A test named "as before #3865" pins
// a hold that costs one exchange when the reply handed nothing over to type now. A test named "as
// built today" pins a reading that is open to question.
describe('typedCommands, the misreads of #3865', () => {
  test('"you should", "you must" and "you have to" inside a sentence are held as before #3865, a suggestion or a report among them', () => {
    expect(typedCommands('This feature is big enough that you should start `/plan-council` for it.')).toEqual(['/plan-council'])
    expect(typedCommands('I think you should run `/plan-lite` on this before we build.')).toEqual(['/plan-lite'])
    expect(typedCommands('The README says you should run `/init` first.')).toEqual(['/init'])
    expect(typedCommands('In the old design you must type `/compact` yourself, which is the problem.')).toEqual(['/compact'])
    // The session's own finding, and a sentence that ends on this design, hand the command over.
    expect(typedCommands("I've found that you must run `/reload-plugins` for the rewritten guard to load.")).toEqual(['/reload-plugins'])
    expect(typedCommands('In the old build the guard loaded by itself; in this one you must run `/reload-plugins`.')).toEqual(['/reload-plugins'])
  })
  test('"you should", "you must" and "you have to" leading a sentence or a clause are held', () => {
    expect(typedCommands('You should now run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('I cannot clear it myself; you have to type `/goal clear`.')).toEqual(['/goal'])
    expect(typedCommands('The fix is merged, so you should run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('To load it, you have to run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('That means you must type `/compact` before the next turn.')).toEqual(['/compact'])
    expect(typedCommands('The fix is merged and you should now run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('The queued compact cannot run but you have to type `/compact` before the next turn.')).toEqual(['/compact'])
    expect(typedCommands("I can't type slash commands, so you'll have to run `/reload-plugins`.")).toEqual(['/reload-plugins'])
  })
  test('"you have to" and "you must" are held however the sentence opens, with or without a comma', () => {
    expect(typedCommands('Before I can go on you have to type `/compact`.')).toEqual(['/compact'])
    expect(typedCommands('After the merge you must run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands("For this to load you'll have to run `/reload-plugins`.")).toEqual(['/reload-plugins'])
  })
  test('"that", "why", "said" and "found" before "you must" are held as before #3865, in a report as in a hand over', () => {
    expect(typedCommands('The upshot is that you must run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('I cannot type slash commands, which is why you must run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('As I said you must run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('The guide explains why you should run `/sync-config` on both Macs.')).toEqual(['/sync-config'])
    expect(typedCommands('The second review found that you must type `/reload-plugins` twice on that build.')).toEqual(['/reload-plugins'])
    expect(typedCommands('I told the builder that you should run `/reload-plugins` only after the merge.')).toEqual(['/reload-plugins'])
  })
  test('a suggestion with "should" is held with a moment to type it or without one', () => {
    expect(typedCommands('I think you should run `/reload-plugins` now.')).toEqual(['/reload-plugins'])
    expect(typedCommands('This session is long enough that you should type `/compact` right away.')).toEqual(['/compact'])
    expect(typedCommands('I think you have to run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('The context is so full that you should run `/compact`.')).toEqual(['/compact'])
  })

  test('"is yours:" followed by a choice between commands is held for the first, as before #3865', () => {
    expect(typedCommands('The call is yours: `/plan-lite` is lighter and `/plan-council` goes deeper.')).toEqual(['/plan-lite'])
    expect(typedCommands('The decision is yours: keep `/plan-lite` or move to `/plan-council`.')).toEqual(['/plan-lite'])
    // "Or" between two steps is no choice between them.
    expect(typedCommands('Both steps are yours: `/compact` (or the next edit fails), then `/reload-plugins`.')).toEqual(['/compact'])
  })
  test('"is yours:" followed by what to do with the command, or by the command alone, is held', () => {
    expect(typedCommands('Next is yours: paste the brief below into `/plan-council`.')).toEqual(['/plan-council'])
    expect(typedCommands('The next step is yours: `/plan-council`.')).toEqual(['/plan-council'])
    expect(typedCommands('The next step is yours: `/plan-council` with the brief below.')).toEqual(['/plan-council'])
  })
  test('"is yours:" followed by one command is held whatever is said of it, and so are two commands that are two steps', () => {
    expect(typedCommands('The last step is yours: `/reload-plugins` will load the new guard.')).toEqual(['/reload-plugins'])
    expect(typedCommands('The choice is yours: `/compact`.')).toEqual(['/compact'])
    expect(typedCommands('The next two steps are yours: `/compact`, then `/reload-plugins`.')).toEqual(['/compact'])
    expect(typedCommands('Next is yours: `/plan-lite` for a quick plan or `/plan-council` for the panel.')).toEqual(['/plan-lite'])
  })

  test('a label that speaks to Dan and names the session\'s own work is held, as before #3865', () => {
    expect(typedCommands('After you approve the plan I will do two things: run `/code-review` on the diff and merge it.')).toEqual(['/code-review'])
    expect(typedCommands('What I will do for you next:\n1. Run `/code-review` on the diff.')).toEqual(['/code-review'])
    // The same words lead a hand over, with nothing of Dan said after them.
    expect(typedCommands('Before I tell you what I will do with the branch: type `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('You have seen everything I will do. What is left is one command:\n1. Type `/reload-plugins` in this session.')).toEqual(['/reload-plugins'])
  })
  test('a label that says "I will" and then what Dan does hands the command to him', () => {
    expect(typedCommands('I will keep going after you do one thing: type `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('What I will do after you have done your part: type `/reload-plugins`.')).toEqual(['/reload-plugins'])
    // "I will" of something other than the list that follows names no work of the session's there.
    expect(typedCommands("While I'll watch the build for you: run `/reload-plugins`.")).toEqual(['/reload-plugins'])
    expect(typedCommands('I ask two things:\n1. Run `/reload-plugins`.\n2. Tell me what the band shows.')).toEqual(['/reload-plugins'])
  })
  test('as built today, the session\'s own plan under a label that names nobody is held', () => {
    expect(typedCommands('Next: run `/code-review` on the diff, then merge.')).toEqual(['/code-review'])
    expect(typedCommands('Before merging:\n- Run `/no-ai-tells` on the description')).toEqual(['/no-ai-tells'])
    // The same shape is a hand over, which is why it is held.
    expect(typedCommands('To plan it: type `/plan-lite`.')).toEqual(['/plan-lite'])
  })
  test('a label that says the session needs something from Dan hands the command to him', () => {
    expect(typedCommands('**One thing I need from you:** type `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('One thing I will need from you: type `/reload-plugins`.')).toEqual(['/reload-plugins'])
  })

  test('an imperative after ", then" in a sentence of imperatives is held', () => {
    expect(typedCommands('Close the other tab, then type `/compact`.')).toEqual(['/compact'])
    expect(typedCommands('Run `/reload-plugins`, then type `/compact`.')).toEqual(['/reload-plugins', '/compact'])
    expect(typedCommands('Close the other tab, and then type `/compact`.')).toEqual(['/compact'])
  })
  test('", then" after the session\'s own work, or after a condition, passes', () => {
    expect(typedCommands("I'll merge it, then run `/code-review`.")).toEqual([])
    expect(typedCommands('If you want a fuller plan, then run `/plan-council`.')).toEqual([])
  })
  test('"go ahead and" before the imperative is held', () => {
    expect(typedCommands('Go ahead and run `/reload-plugins`.')).toEqual(['/reload-plugins'])
  })
  test('a wording added by #3865 is read in a sentence of up to 1,000 characters, and as built today in none longer', () => {
    const long = (words: number): string => `${'The guard reads the short name of the tool '.repeat(words)}first`
    expect(long(21).length).toBeLessThan(950)
    expect(typedCommands(`${long(21)}, then type \`/compact\`.`)).toEqual(['/compact'])
    expect(typedCommands(`The merge is done. ${long(21)}, then type \`/compact\`. ${long(21)}.`)).toEqual(['/compact'])
    expect(long(24).length).toBeGreaterThan(1000)
    expect(typedCommands(`${long(24)}, then type \`/compact\`.`)).toEqual([])
    // A wording the check read before #3865 is read at any length.
    expect(typedCommands(`${long(24)}, so type \`/compact\`.`)).toEqual(['/compact'])
  })

  test('"before anything else" is no standing rule, and "on anything other people will read" is one', () => {
    expect(typedCommands('Run `/reload-plugins` before anything else.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/no-ai-tells` on anything other people will read.')).toEqual([])
  })
  test('a web word naming something built for web addresses does not make the command a route', () => {
    expect(typedCommands('Type `/reload-plugins` to load the new URL guard.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Paste this to plan the route check:\n\n```\n/plan-council Plan the route check\n```')).toEqual(['/plan-council'])
    expect(typedCommands('Start `/login` and watch the redirect.')).toEqual([])
    expect(typedCommands('The endpoint to probe is:\n\n```\n/health\n```')).toEqual([])
  })
  test('a code block is judged by the sentence that introduces it, not by the sentence before that one', () => {
    expect(typedCommands('You ran the first half. Paste the second:\n\n```\n/plan-council Plan the rest\n```')).toEqual(['/plan-council'])
    expect(typedCommands('The route check is fixed. Paste this to plan the rest:\n```\n/plan-council Plan the rest\n```')).toEqual(['/plan-council'])
    expect(typedCommands('You typed this a minute ago:\n\n```\n/compact\n```')).toEqual([])
    expect(typedCommands('Paste the first half. You ran this one already:\n\n```\n/compact\n```')).toEqual([])
    // An offer in the sentence before says nothing of the block either.
    expect(typedCommands('You could do the rest by hand. Paste this:\n\n```\n/goal clear\n```')).toEqual(['/goal'])
  })
  test('a list under a line saying what the session needs is Dan\'s, and one under what it did or will do is its own', () => {
    expect(typedCommands('I need two things:\n1. Run `/reload-plugins`.\n2. Tell me what the band shows.')).toEqual(['/reload-plugins'])
    expect(typedCommands('What I did:\n1. Run `/code-review` on the diff.')).toEqual([])
    expect(typedCommands('What I will do next:\n1. Run `/code-review` on the diff.')).toEqual([])
  })

  test('a code block never closed hides nothing after it', () => {
    expect(typedCommands('Here is the diff:\n```\n- old line\nType `/reload-plugins` to load it.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Paste this:\n```\n/goal clear')).toEqual(['/goal'])
  })
  test('file text inside a code block that is closed still passes', () => {
    expect(typedCommands('Here is the skill text:\n\n```\nRun `/sync-config` after each pull.\n```')).toEqual([])
    // With no word of its own that excuses it, only the block does.
    expect(typedCommands('Here is the note it wrote:\n\n```\nType `/reload-plugins` to load it.\n```')).toEqual([])
  })

  test('a command handed over for later is held, as before #3865, and the session answers the hold in one line', () => {
    expect(typedCommands('For the morning: run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/reload-plugins` when you are back.')).toEqual(['/reload-plugins'])
    expect(typedCommands("When you're back, run `/reload-plugins`.")).toEqual(['/reload-plugins'])
    expect(typedCommands('Type `/reload-plugins` tomorrow.')).toEqual(['/reload-plugins'])
    expect(typedCommands('For the morning, paste this:\n\n```\n/plan-council Plan the import\n```')).toEqual(['/plan-council'])
    expect(typedCommands('Run `/sync-config` on the work MacBook tomorrow.')).toEqual(['/sync-config'])
    expect(typedCommands('Type `/reload-plugins` in the morning and the new band will show.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Paste this tomorrow:\n\n```\n/plan-council Plan the import\n```')).toEqual(['/plan-council'])
    // A time beside the command can be a warning, or said of something else, while the command is to type at once.
    expect(typedCommands('For tomorrow: run `/sync-config` before you shut the lid.')).toEqual(['/sync-config'])
    expect(typedCommands('Run `/reload-plugins` tomorrow and the nightly job will already have failed, so do it before you stop.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Tomorrow, the deploy runs at nine, so paste this before you stop for the day:\n\n```\n/reload-plugins\n```')).toEqual(['/reload-plugins'])
  })
  test('a word meaning at once beside a time for later is held', () => {
    expect(typedCommands('For the morning: run `/reload-plugins` now.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Type `/compact` tonight when you are back.')).toEqual(['/compact'])
    expect(typedCommands("When you're back, run `/reload-plugins` first.")).toEqual(['/reload-plugins'])
    expect(typedCommands('For the morning, paste this now:\n\n```\n/plan-council Plan the import\n```')).toEqual(['/plan-council'])
    // As built today, only the first of two commands under one verb is read. The turn is held for it,
    // so the session is asked, though the ask names the command for tomorrow and not the one to type at once.
    expect(typedCommands('Run `/sync-config` tomorrow and `/compact` now.')).toEqual(['/sync-config'])
    expect(typedCommands('Run `/sync-config` tomorrow, then type `/compact` now.')).toEqual(['/sync-config', '/compact'])
  })
  test('a time that does not end the words right after the command is said of something else, and held', () => {
    expect(typedCommands('Run `/reload-plugins` in the morning-report tab.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/compact` in the session that ends tomorrow.')).toEqual(['/compact'])
    expect(typedCommands('Run `/reload-plugins` or lose the fix by tomorrow.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/reload-plugins` so the guard is live in the morning.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/compact` since the long run starts tomorrow.')).toEqual(['/compact'])
    expect(typedCommands('Run `/reload-plugins` before you go, then when you get back the band will be there.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Type this in the morning session tab:\n\n```\n/reload-plugins\n```')).toEqual(['/reload-plugins'])
  })
  test('a label that says more than the time is no time for later, and held', () => {
    expect(typedCommands('Tomorrow is too late: run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Before the morning sync: run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Your next step for the morning sync is `/sync-config`.')).toEqual(['/sync-config'])
  })
  test('a time said in the reason for the command, or in telling what happened, is not when to type it', () => {
    expect(typedCommands('Run `/reload-plugins` to load the guard I merged in the morning.')).toEqual(['/reload-plugins'])
    expect(typedCommands('The guard I merged in the morning needs you to type `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/reload-plugins` so the next session loads the guard.')).toEqual(['/reload-plugins'])
    expect(typedCommands("Type `/compact` before tomorrow's run.")).toEqual(['/compact'])
    // A colon inside a time of day ends no label.
    expect(typedCommands('The compact I queued in the morning at 3:52 never ran, so type `/compact` now.')).toEqual(['/compact'])
  })
  test('a command the label or the next sentence puts off to the morning is held, as before #3865', () => {
    expect(typedCommands('A note for the morning: the old guard stays loaded until you run `/reload-plugins`.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/reload-plugins` when you wake.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Loading the new guard needs you to type `/reload-plugins`. It can wait for the morning.')).toEqual(['/reload-plugins'])
    expect(typedCommands('The old copy stays loaded until you run `/reload-plugins`. I have put that down for the morning.')).toEqual(['/reload-plugins'])
    // "That" in the next sentence can name something else.
    expect(typedCommands('Type `/reload-plugins` ahead of the migration. That can wait until tomorrow, the reload cannot.')).toEqual(['/reload-plugins'])
  })
  test('a next sentence that puts something else off, or says more of the command, leaves it held', () => {
    expect(typedCommands('Type `/compact` now. The merge queue can wait for the morning.')).toEqual(['/compact'])
    expect(typedCommands('Type `/compact` now. It is the only way to shrink this session.')).toEqual(['/compact'])
    expect(typedCommands('Type `/compact` now.\n\nThat list is for the morning.')).toEqual(['/compact'])
    expect(typedCommands('Run `/reload-plugins`. This cannot wait for the morning.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/reload-plugins`. It can wait no longer.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/reload-plugins`. This branch can wait.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/reload-plugins`. Do it before the review, and that can wait.')).toEqual(['/reload-plugins'])
    // After a clause, "it" can be whatever that clause spoke of.
    expect(typedCommands('Run `/reload-plugins`. The merge queue is stuck, and it can wait for the morning.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/reload-plugins`. Nothing is wrong with the merge queue, and it can wait for the morning.')).toEqual(['/reload-plugins'])
    // The command's own sentence says now, which the next sentence cannot take back.
    expect(typedCommands('Type `/compact` now. It can wait for the morning.')).toEqual(['/compact'])
  })
  test('another way offered in the next sentence leaves the command held, as before #3865, and so does a consequence there', () => {
    expect(typedCommands('To free some room, type `/compact`. Or open a new session and carry on from the note.')).toEqual(['/compact'])
    // The new tab can be where the same command still has to be typed.
    expect(typedCommands('Type `/reload-plugins` in this tab. Or open a new tab and do it there.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Type `/compact` now. Or the next request will fail.')).toEqual(['/compact'])
    expect(typedCommands('Type `/compact`. Or leave it and this session ends at the limit.')).toEqual(['/compact'])
    expect(typedCommands('Run `/reload-plugins`. Or start with the pull, both are needed.')).toEqual(['/reload-plugins'])
  })
  test('a command handed over for a moment that is Dan\'s to choose today is held', () => {
    expect(typedCommands("When you're ready, start `/plan-council` with this brief:")).toEqual(['/plan-council'])
    expect(typedCommands('The old area check is still loaded, so run `/reload-plugins` when you get a moment.')).toEqual(['/reload-plugins'])
  })
  test('a command put off in any other words is held too', () => {
    expect(typedCommands('The old copy stays loaded until you run `/reload-plugins`. That is noted for the morning.')).toEqual(['/reload-plugins'])
    // "It can wait" comes after a clause of the next sentence, where "it" could name something else.
    expect(typedCommands('Loading the new guard needs you to type `/reload-plugins`. Nothing tonight depends on it, and it can wait for the morning.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/reload-plugins`. No test needs it tonight, so it can wait until tomorrow.')).toEqual(['/reload-plugins'])
    // The label names the time among other words.
    expect(typedCommands('Something to look for in the morning: the old copy stays loaded until you run `/reload-plugins`.')).toEqual(['/reload-plugins'])
  })
  test('as built today, a loose time is read as now and held', () => {
    expect(typedCommands('Run `/reload-plugins` at your convenience.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/reload-plugins` before the next build.')).toEqual(['/reload-plugins'])
  })
  test('a command offered beside a new session is held, as before #3865, and so is one with its consequence after "or"', () => {
    expect(typedCommands('Run `/compact`, or start a fresh session.')).toEqual(['/compact'])
    expect(typedCommands('Run `/reload-plugins` or the new guard stays unloaded.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/reload-plugins` here, or open a new session and run the same command there.')).toEqual(['/reload-plugins'])
  })
  test('"or" after the command leaves it held, whatever follows', () => {
    expect(typedCommands('Run `/reload-plugins`, or keep seeing the old error on every edit.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/reload-plugins`, or leave me stuck here.')).toEqual(['/reload-plugins'])
    expect(typedCommands('Run `/reload-plugins` here, or open a new tab and run it there.')).toEqual(['/reload-plugins'])
    // Before the command, "or" is said of something else.
    expect(typedCommands('Stay here or open a new session, as you like: run `/reload-plugins` in it.')).toEqual(['/reload-plugins'])
    // The words that introduce a block cannot name another way: the block is what they hand over.
    expect(typedCommands('Paste this, or open a new session:\n\n```\n/reload-plugins\n```')).toEqual(['/reload-plugins'])
  })
})

// A hook that never yields is stopped after about six seconds and the turn ends unheld, so the work
// the check does is part of what it holds. It is counted in the steps its patterns take
// (tests/regex-work.ts), never timed: a time measures the Mac's load as much as the check, and a
// count is the same however busy the Mac is. Each count is judged against plain words of the same
// length, or against the check as it was, never against a fixed number.
describe('typedCommands, the cost of a long reply', () => {
  const work = (text: string): number => workOf(() => typedCommands(text))
  // Long enough that every slowdown the limits below guard against shows, each limit set between
  // what the check as it is counts and what the least of those slowdowns counts.
  const of = (unit: string): string => unit.repeat(Math.ceil(10_000 / unit.length))
  let plainWords = 0
  const plain = (): number => (plainWords ||= work(of('word ')))
  // After ", then" the words that may lead an imperative run on: read again from every comma, they
  // cost the square of the reply's length (second review of pull request 3889).
  // A wording added by #3865 is judged from the start of its sentence, so one sentence holding
  // hundreds of them cost the square of its length too, until a sentence that long was left unread.
  const added = ['; then run `/sync-config` on the work MacBook tomorrow', ", so you'll have to run `/reload-plugins`", ', go ahead and run `/compact`', ' your next step is to use `/plan-lite`,']
  for (const unit of ['and ', 'so ', 'but ', 'then ', ', so ', ', then ', ', then so', ', and then so', ', then now', '; then go ahead and', ...added, 'and you must run ', 'you should ', 'or ', 'it can wait ', 'tomorrow ', 'is yours: ']) {
    test(`10,000 characters of "${unit}" cost no more than five times plain words of that length`, () => {
      expect(work(of(unit)) / plain()).toBeLessThan(5)
    })
  }

  // What #3865 adds may not add to what a reply cost before it (third review of pull request 3889):
  // where the check as it was takes seconds, a part more is a hold lost to the six second stop. Each
  // reply is counted on the check as it was (tests/typed-main.ts) and on the check as it is, and each
  // limit is set between what the check as it is counts and what the slowdown it guards against counts.
  const against = (text: string): number => work(text) / workOf(() => before.typedCommands(text))
  test('a run of spaces costs what it cost before #3865, and not a tenth more', () => {
    // The check as it was looks behind over the white space before every position (#3891). A wording
    // added by #3865 that does the same from every space of a run adds its own square to that one,
    // after a full stop and after a comma.
    expect(against(`Type \`/reload-plugins\` in this tab.${' '.repeat(375)}The band will change.`)).toBeLessThan(1.1)
    expect(against(`Close the tab,${' '.repeat(375)}`)).toBeLessThan(1.1)
  })
  test('a run of open brackets is not read a second time by the added judge', () => {
    // An aside in brackets is looked for from every open bracket of a run, to the end of the line.
    expect(against(`I need this. Type \`/reload-plugins\` if ${'('.repeat(2000)}`)).toBeLessThan(1.5)
    // After a code block never closed the check as it was reads no sentence, and does little work.
    expect(against(`\`\`\`\nType \`/reload-plugins\` ${'('.repeat(10_000)}`)).toBeLessThan(5)
  })
  test('a run of asides in brackets, which leaves a run of spaces, is not read a second time by the added judge', () => {
    expect(against(`I need this. Type \`/reload-plugins\` if ${'(a) '.repeat(750)}`)).toBeLessThan(1.5)
  })
  test('the added judge reads a sentence once for a command it hands over 400 times', () => {
    // After a code block never closed the check as it was stops at "inside a block", and the added
    // judge reads the whole sentence: asked of every wording in it, that is the square of the sentence.
    const said = `\`\`\`\n${'you must run `/reload-plugins` '.repeat(400)}`
    expect(typedCommands(said)).toEqual(['/reload-plugins'])
    expect(against(said)).toBeLessThan(3)
  })

  // #3891: each shape counted at 500 characters and at four times that. A reading that grows in step
  // with the reply's length counts about four times as much (plain words: 3.99), one that grows as
  // the square about sixteen (the check before #3891: 12.6 to 15.8 on these shapes). The limit sits
  // between the two.
  const GROWS_IN_STEP = 8
  const growth = (make: (n: number) => string): number => {
    const whole = (n: number): number =>
      workOf(() => {
        const text = make(n)
        apartFromTyped(text, typedCommands(text))
      })
    return whole(2000) / whole(500)
  }
  const shapes: [string, (n: number) => string][] = [
    ['", so then" repeated, the words that may lead an imperative run on from every comma', n => of(', so then').slice(0, n)],
    ['"is yours:" and one command repeated in one sentence', n => of('is yours: `/compact` ').slice(0, n)],
    ['"is yours:" and two commands repeated in one sentence', n => of('is yours: `/compact` `/reload-plugins` ').slice(0, n)],
    ['"For the morning: type" and a command repeated in one sentence', n => of('For the morning: type `/compact` ').slice(0, n)],
    ['a run of open brackets after a hand over', n => `Type \`/reload-plugins\` ${'('.repeat(n)}`],
    ['a run of spaces after a hand over', n => `Type \`/reload-plugins\` ${' '.repeat(n)}`],
  ]
  for (const [name, make] of shapes) {
    test(`${name}: four times the length costs under eight times the work`, () => {
      expect(growth(make)).toBeLessThan(GROWS_IN_STEP)
    })
  }

  // A count sees only the steps the patterns take, and the hook is stopped about six seconds in
  // whatever the time went on, so the whole check is also timed: a loop or a scan in its own code is
  // in no count. Timed against the check as it was on the same replies, turn about in the same run,
  // so the Mac's load falls on both alike: fifty replies at a time, the least of five runs of each
  // kept for every fifty, so a burst of load lands on a few milliseconds of one side, not on all of
  // it. The limit is wide so that a busy Mac never reaches it and only a gross slowdown does.
  const SLOWER_THAN_BEFORE = 25
  test('every reply of the three reviews takes the whole check under twenty-five times what the check as it was took', () => {
    const texts = [...REPLIES.map(r => r[4]), ...REPLIES_2.map(r => r[3]), ...REPLIES_3.map(r => r[3])]
    const timed = (check: { typedCommands: (text: string) => string[]; apartFromTyped: (text: string, commands: readonly string[]) => string }, part: readonly string[]): number => {
      const t0 = performance.now()
      for (const text of part) check.apartFromTyped(text, check.typedCommands(text))
      return performance.now() - t0
    }
    let was = 0
    let now = 0
    for (let at = 0; at < texts.length; at += 50) {
      const part = texts.slice(at, at + 50)
      let partWas = Number.POSITIVE_INFINITY
      let partNow = Number.POSITIVE_INFINITY
      for (let i = 0; i < 5; i++) {
        partWas = Math.min(partWas, timed(before, part))
        partNow = Math.min(partNow, timed({ typedCommands, apartFromTyped }, part))
      }
      was += partWas
      now += partNow
    }
    expect(now / was).toBeLessThan(SLOWER_THAN_BEFORE)
  })
})

// #3891 made three readings faster by reading a run once, each written to answer exactly as the
// pattern it stands for. Each is held to that pattern over replies built from the pieces it reads:
// the same seed every run, so a failure names a reply that fails again.
describe('typedCommands, the readers written for speed answer as the patterns they stand for', () => {
  let seed = 3891
  const next = (n: number): number => {
    seed = (seed * 1103515245 + 12345) % 2147483648
    return seed % n
  }
  const pick = (pieces: readonly string[]): string => pieces[next(pieces.length)] ?? ''
  const generated = (pieces: readonly string[], count: number, longest: number): string[] => {
    seed = 3891
    return Array.from({ length: count }, () => Array.from({ length: 1 + next(longest) }, () => pick(pieces)).join(''))
  }
  const LEADING = ['please', 'so', 'and', 'now', 'next', 'then', 'first', 'finally', 'also', 'just', 'when convenient', 'when you can', 'when you get a moment', "when you're ready", 'when you are back', "when you're done", 'after that', 'after this', 'after those two', 'after these steps', 'after both step', 'after that three', 'once that is done', 'once both are done', 'go ahead and', 'Then', 'SO', 'Also', 'alsoso', 'nowhere', 'thenso', 'when you', 'after', 'once']
  const VERB = ['type', 'run', 'start', 'paste', 'invoke', 'launch', 'kick off', 'Type', 'RUN', 'use', 'restart', 'typed', 'running', 'kick']
  const OBJECT = [' `/compact`', ' **`/reload-plugins`**', ' "/plan-lite"', ' /sync-config', ' the command `/goal clear`', ' the `/db-apply` skill', ' `/Applications`', ' `/x/y`', ' `/a:b`', ' /tmp/build.log', ' it', ' the', ' command', '`/compact`']
  const BETWEEN = [' ', '  ', ', ', ',  ', ' ,', ',', '\n', '\n\n', '\t', ' \n ', '. ', '.', ': ', ':** ', '; ', '! ', '? ', '") ', '1. ', '- ', '**', '> ', '"', 'x']
  test('imperatives() gives every match matchAll gives on IMPERATIVE, with the same place, words and command', () => {
    // Each reply is a few stretches of a start, words that may lead, a verb and an object, so many match.
    const AFTER_WORD = [' ', ' ', ', ', '  ', '\n', ' ,', ',', '']
    seed = 3891
    const stretch = (): string => pick(BETWEEN) + Array.from({ length: next(9) }, () => pick(LEADING) + pick(AFTER_WORD)).join('') + pick(VERB) + pick(OBJECT)
    const replies = Array.from({ length: 6000 }, () => Array.from({ length: 1 + next(4) }, stretch).join(''))
    const differ = replies.filter(text => JSON.stringify(imperatives(text)) !== JSON.stringify([...text.matchAll(IMPERATIVE)].map(m => ({ index: m.index, 0: m[0], 1: m[1] }))))
    const matched = replies.filter(text => imperatives(text).length > 0).length
    // Enough of them match, at a start after a run of words that may lead, for the comparison to say something.
    expect([replies.length, differ.slice(0, 3), matched > 1000]).toEqual([6000, [], true])
  })
  test('imperatives() matches after a long run of words that may lead, and at every kind of start, as the pattern does', () => {
    const replies: string[] = []
    for (const start of ['', 'Done. ', 'Done, ', 'Done; ', 'Here: ', '**Yours:** ', '1. ', '- ', '\n', 'x ', 'Done, then, ']) {
      for (const run of ['', 'so then, '.repeat(40), 'so\n'.repeat(40), 'then, so '.repeat(40), 'after those two, '.repeat(5)]) {
        for (const end of ['type `/compact`', 'type the file', 'so.', '']) replies.push(start + run + end, `${start + run + end} and ${start}${run}run \`/sync-config\``)
      }
    }
    const differ = replies.filter(text => JSON.stringify(imperatives(text)) !== JSON.stringify([...text.matchAll(IMPERATIVE)].map(m => ({ index: m.index, 0: m[0], 1: m[1] }))))
    expect([replies.length, differ.slice(0, 3)]).toEqual([440, []])
  })
  const WORDS = ['(', ')', '(a)', '(\n', '\n', ';', ',', ', ', ' then', ' and then', 'then', ' athen', ' thenx', '  ', '\t', ' ', 'word', ',then', ', and  then', '.']
  test('withoutAsides() gives what replacing every aside in brackets with a space gives', () => {
    const replies = generated(WORDS, 6000, 40)
    expect([replies.length, replies.filter(w => withoutAsides(w) !== w.replace(/\([^)\n]*\)/g, ' ')).slice(0, 3)]).toEqual([6000, []])
  })
  test('goesOnAt() gives where a semicolon or "then" after white space is first found', () => {
    const replies = generated(WORDS, 6000, 40)
    expect([replies.length, replies.filter(w => goesOnAt(w) !== w.search(/;|,?\s+(?:and\s+)?then\b/)).slice(0, 3)]).toEqual([6000, []])
  })
})

// The three reviews of pull request 3889. A miss (a command to type now left in prose) is the fault the
// check exists to stop, and a false hold costs one exchange. So #3865 adds no rule that lets a reply
// pass: every reply the check held before it is held now. The check as it was is kept in
// tests/typed-main.ts and run here beside the check as it is, over every invented reply of the
// reviews: the table of tests/typed-replies.ts (the first review's 238), tests/typed-replies-2.ts
// (the second review's, less three rows that name a person or a home folder) and
// tests/typed-replies-3.ts (the third review's 184).
type Check = { typedCommands: (text: string) => string[]; apartFromTyped: (text: string, commands: readonly string[]) => string }
const NOW: Check = { typedCommands, apartFromTyped }
const BEFORE: Check = before
const TABLE: readonly Reply2[] = REPLIES.map(([id, kind, , want, text]) => [id, kind, want, text])
// A reply that hands commands over is held when every one is named; any other when one is named.
const heldBy = (check: Check, [, kind, want, text]: Reply2): boolean => {
  const got = check.typedCommands(text)
  return kind === 'H' ? want.every(c => got.includes(c)) : got.length > 0
}
const turnHeldBy = (check: Check, reply: Reply2): boolean => check.typedCommands(reply[3]).length > 0
// What a turn with no steps card is asked besides its commands (hooks/register.tsx): whether the
// words left, once those that hand its commands over are out, hand Dan another step.
const secondAsk = (check: Check, text: string): boolean => {
  const commands = check.typedCommands(text)
  return waitingPhrase(commands.length ? check.apartFromTyped(text, commands) : text) !== null
}
const count = (replies: readonly Reply2[], kind: Reply2[1], is: (reply: Reply2) => boolean): number => replies.filter(r => r[1] === kind && is(r)).length

describe('typedCommands, never passing a reply the check held before #3865', () => {
  const sets: readonly [string, readonly Reply2[], Readonly<Record<Reply2[1], readonly [all: number, before: number, now: number, turnBefore: number, turnNow: number]>>][] = [
    ['the first review, 238 replies', TABLE, { H: [155, 143, 152, 143, 152], N: [72, 15, 19, 15, 19], L: [11, 11, 11, 11, 11] }],
    ['the second review, 374 replies', REPLIES_2, { H: [251, 205, 219, 213, 227], N: [85, 20, 36, 20, 36], L: [38, 35, 35, 35, 35] }],
    ['the third review, 184 replies', REPLIES_3, { H: [126, 65, 106, 65, 106], N: [58, 4, 14, 4, 14], L: [0, 0, 0, 0, 0] }],
  ]
  const everyFenceCloses = (text: string): boolean => text.split('\n').filter(line => /^[ \t]*(?:```|~~~)/.test(line)).length % 2 === 0
  const namesNothingNew = (text: string): boolean => NOW.typedCommands(text).every(c => BEFORE.typedCommands(text).includes(c))
  for (const [name, replies, figures] of sets) {
    test(`${name}: no reply held before is passed now, by command or by turn`, () => {
      expect(replies.filter(r => heldBy(BEFORE, r) && !heldBy(NOW, r)).map(r => r[0])).toEqual([])
      expect(replies.filter(r => turnHeldBy(BEFORE, r) && !turnHeldBy(NOW, r)).map(r => r[0])).toEqual([])
      // Not one command named before is left out now, whatever the reply was written to show.
      expect(replies.filter(r => BEFORE.typedCommands(r[3]).some(c => !NOW.typedCommands(r[3]).includes(c))).map(r => r[0])).toEqual([])
    })
    test(`${name}: how many are held before and now, by command and by turn`, () => {
      for (const kind of ['H', 'N', 'L'] as const) {
        const got = [count(replies, kind, () => true), count(replies, kind, r => heldBy(BEFORE, r)), count(replies, kind, r => heldBy(NOW, r)), count(replies, kind, r => turnHeldBy(BEFORE, r)), count(replies, kind, r => turnHeldBy(NOW, r))]
        expect([kind, ...got]).toEqual([kind, ...figures[kind]])
      }
    })
    test(`${name}: a second ask made before is made now, or the reply is asked about a command it was not asked about before`, () => {
      const lost = replies.filter(r => secondAsk(BEFORE, r[3]) && !secondAsk(NOW, r[3]))
      expect(lost.filter(r => namesNothingNew(r[3])).map(r => r[0])).toEqual([])
    })
    test(`${name}: where no command is named that was not named before, the words left for the second ask are the words left before`, () => {
      // A code block never closed apart: there the words after its paragraph are left to be read.
      const same = replies.filter(r => namesNothingNew(r[3]) && everyFenceCloses(r[3]))
      expect(same.length).toBeGreaterThan(replies.length / 2)
      expect(same.filter(r => NOW.apartFromTyped(r[3], NOW.typedCommands(r[3])) !== BEFORE.apartFromTyped(r[3], NOW.typedCommands(r[3]))).map(r => r[0])).toEqual([])
    })
  }
  test('the table records what the check before #3865 answers, on every row', () => {
    expect(REPLIES.filter(r => heldBy(BEFORE, [r[0], r[1], r[3], r[4]]) !== r[2]).map(r => r[0])).toEqual([])
  })
  test('the classes of hand over the second review found passed are held, two replies of each', () => {
    const classes = ['C01', 'C04', 'C11', 'C12', 'D02', 'D03', 'E01', 'E05', 'F10', 'P151', 'F50', 'P164', 'F32', 'P174', 'F40', 'P182', 'G03', 'G04', 'T01', 'T06', 'C22', 'C23']
    const found = REPLIES_2.filter(r => classes.includes(r[0]))
    expect(found.length).toBe(classes.length)
    expect(found.filter(r => !turnHeldBy(NOW, r)).map(r => r[0])).toEqual([])
  })
})

const held = ([, kind, , want, text]: Reply): boolean => {
  const got = typedCommands(text)
  return kind === 'H' ? want.every(c => got.includes(c)) : got.length > 0
}
const ids = (replies: readonly Reply[]): string[] => replies.map(r => r[0])

describe('typedCommands, the table of invented replies', () => {
  test('the table has 155 commands to type now, 143 of them held before #3865, 72 replies that hand nothing over and 11 for later', () => {
    expect(REPLIES.filter(r => r[1] === 'H').length).toBe(155)
    expect(REPLIES.filter(r => r[1] === 'H' && r[2] === HELD).length).toBe(143)
    expect(REPLIES.filter(r => r[1] === 'N').length).toBe(72)
    expect(REPLIES.filter(r => r[1] === 'L').length).toBe(11)
    expect(new Set(ids(REPLIES)).size).toBe(REPLIES.length)
  })
  for (const [id, , , want, text] of REPLIES.filter(r => r[1] === 'H' && r[2] === HELD)) {
    test(`${id}, a command to type now that was held before #3865, is still held`, () => {
      const got = typedCommands(text)
      expect(want.filter(c => !got.includes(c))).toEqual([])
    })
  }
  test('of the 12 commands to type now that were missed before #3865, nine are held and three are still missed, as built today', () => {
    const missedBefore = REPLIES.filter(r => r[1] === 'H' && r[2] === PASSED)
    expect(ids(missedBefore.filter(held))).toEqual(['H094', 'H108', 'H111', 'H123', 'H124', 'H125', 'H126', 'H127', 'H148'])
    // "anything new" read as a standing rule, a block fenced with tildes, and "later is too late".
    expect(ids(missedBefore.filter(r => !held(r)))).toEqual(['H023', 'H112', 'H149'])
  })
  test('every one of the 11 commands handed over for later, with a loose time or beside a new session is held, as before #3865', () => {
    const later = REPLIES.filter(r => r[1] === 'L')
    expect(ids(later.filter(r => !held(r)))).toEqual([])
  })
  test('as built today, 19 of the 72 replies that hand nothing over are held, each at the cost of one exchange', () => {
    const nothing = REPLIES.filter(r => r[1] === 'N')
    // Held before #3865 as well, all 15 of them: a report, a suggestion, a choice, the session's own
    // list under a label that speaks to Dan, a plan under a label naming nobody, a rule or a help
    // text quoted with no quote marks, and a hand over the session says it made.
    expect(nothing.filter(r => r[2] === HELD).length).toBe(15)
    expect(ids(nothing.filter(r => r[2] === HELD && !held(r)))).toEqual([])
    // Held since #3865: ", then" after imperatives that are the session's own plan, and a project
    // folder of one word after "your next step is to use".
    expect(ids(nothing.filter(r => r[2] === PASSED && held(r)))).toEqual(['N11', 'N25', 'N67', 'N68'])
  })
  test('every row is answered as before #3865, but for the 13 held since', () => {
    const since = ['H094', 'H108', 'H111', 'H123', 'H124', 'H125', 'H126', 'H127', 'H148', 'N11', 'N25', 'N67', 'N68']
    expect(ids(REPLIES.filter(r => held(r) !== (r[2] === HELD || since.includes(r[0]))))).toEqual([])
  })
})

describe('apartFromTyped', () => {
  test('takes out the sentence, or the code block and the line that introduces it, that hands the command over', () => {
    expect(apartFromTyped('The tests pass. Type `/plan-council` with the brief below. Then press Return.', ['/plan-council'])).not.toMatch(/plan-council/)
    expect(apartFromTyped('The tests pass. Type `/plan-council` with the brief below. Then press Return.', ['/plan-council'])).toMatch(/The tests pass\..*Then press Return\./s)
    expect(apartFromTyped('Paste this:\n\n```\n/goal clear\n```\n\nThe deploy is live.', ['/goal']).trim()).toBe('The deploy is live.')
  })
  test('leaves a command it was not asked about, and text that hands none over, as written', () => {
    const said = 'Type `/compact` now. Then run `/reload-plugins`.'
    expect(apartFromTyped(said, ['/compact'])).toMatch(/reload-plugins/)
    expect(apartFromTyped('Merged #12 and the deploy is live.', ['/compact'])).toBe('Merged #12 and the deploy is live.')
  })
  // What the turn's end asks the prose check of a reply once its held commands are out
  // (hooks/register.tsx): a phrase left over is another step, and gets an ask of its own.
  const leftOver = (said: string, commands: readonly string[]) => waitingPhrase(apartFromTyped(said, commands))
  test('asking to be told the command is done, in the next sentence, is the same step: one ask', () => {
    expect(leftOver('Type `/reload-plugins`. Tell me when it is done.', ['/reload-plugins'])).toBeNull()
    expect(leftOver("Type `/reload-plugins`.\n\nTell me once it's loaded.", ['/reload-plugins'])).toBeNull()
    expect(leftOver("Run `/compact`. Tell me it's done.", ['/compact'])).toBeNull()
    expect(leftOver('Type `/reload-plugins`. Tell me when you have run it.', ['/reload-plugins'])).toBeNull()
  })
  test('another step after the command keeps its own ask, a report back on something else included', () => {
    expect(leftOver('Type `/reload-plugins`. Tell me when you have clicked **Approve** on the deploy page.', ['/reload-plugins'])).not.toBeNull()
    expect(leftOver('Run `/reload-plugins`.\nThe deploy is still waiting on you: click **Approve** on the page.', ['/reload-plugins'])).not.toBeNull()
    // Only the sentence right after it: with another between, "it" need not be the command.
    expect(leftOver('Type `/reload-plugins`. The tests pass. Tell me when it is done.', ['/reload-plugins'])).not.toBeNull()
    // Not held, nothing is taken out: the report back is the whole reply's step.
    expect(leftOver('Tell me when it is done.', ['/reload-plugins'])).not.toBeNull()
  })
  test('asking to be told when what the command starts has finished keeps its own ask, as before #3865', () => {
    expect(leftOver('Paste this:\n\n```\n/plan-council Plan the venue import\n```\n\nTell me when the panel has finished.', ['/plan-council'])).not.toBeNull()
    expect(leftOver('Run `/compact`. Tell me once the command is done.', ['/compact'])).not.toBeNull()
    expect(before.apartFromTyped('Run `/compact`. Tell me once the command is done.', ['/compact'])).toBe(apartFromTyped('Run `/compact`. Tell me once the command is done.', ['/compact']))
  })
  test('asking to be told when something else has finished keeps its own ask (#3865)', () => {
    // A word of the command's own name is no sign the report is about it: "the code", "the next".
    expect(leftOver('Run `/code-review` on your branch. Tell me when the code is merged.', ['/code-review'])).not.toBeNull()
    expect(leftOver('Paste this:\n\n```\n/plan-council Plan the venue import\n```\n\nTell me when the deploy has finished.', ['/plan-council'])).not.toBeNull()
    expect(leftOver('Type `/reload-plugins`. Tell me when the panel has finished.', ['/reload-plugins'])).not.toBeNull()
  })
  // Third review of pull request 3889: a wording added by #3865 took its whole sentence out, and
  // with it a step of its own that the check had asked about before.
  for (const id of ['G01', 'G02', 'G03', 'G04', 'G06']) {
    test(`${id}: a second step beside a command handed over again in a wording added by #3865 keeps its own ask, as before #3865`, () => {
      const [, , want, said] = REPLIES_3.find(r => r[0] === id) as Reply2
      expect(typedCommands(said)).toEqual([...want])
      expect(before.typedCommands(said)).toEqual([...want])
      expect(waitingPhrase(before.apartFromTyped(said, want))).not.toBeNull()
      expect(leftOver(said, want)).not.toBeNull()
      expect(apartFromTyped(said, want)).toBe(before.apartFromTyped(said, want))
    })
  }
  test('a wording added by #3865 is taken out with its sentence when the command is named in no wording read before #3865', () => {
    expect(before.typedCommands('You need to click **Allow**, then type `/compact`.')).toEqual([])
    expect(leftOver('You need to click **Allow**, then type `/compact`.', ['/compact'])).toBeNull()
    expect(apartFromTyped('Close the tab, then type `/compact`. The deploy is live.', ['/compact']).trim()).toBe('The deploy is live.')
    // Every sentence that hands it over goes, one that hands the same command over again included.
    expect(apartFromTyped('Close the tab, then type `/compact`. Wait a minute, then type `/compact` again. The deploy is live.', ['/compact']).trim()).toBe('The deploy is live.')
    // Each command by itself: `/compact` is named as before, `/sync-config` only in the added wording.
    const said = 'Type `/compact` now. You need to click **Allow**, then run `/sync-config`.'
    expect(typedCommands(said)).toEqual(['/compact', '/sync-config'])
    expect(leftOver(said, ['/compact'])).not.toBeNull()
    expect(leftOver(said, ['/compact', '/sync-config'])).toBeNull()
  })
  test('a command in a code block never closed takes out its own paragraph, not the rest of the reply (#3865)', () => {
    const said = 'Paste this:\n\n```\n/goal clear\n\nThe deploy is still waiting on you: click **Approve** on the page.'
    expect(typedCommands(said)).toEqual(['/goal'])
    expect(leftOver(said, ['/goal'])).not.toBeNull()
    expect(apartFromTyped(said, ['/goal'])).not.toMatch(/goal clear/)
  })
})

describe('onCard', () => {
  const card = (steps: StepsCard['steps']): StepsCard => ({ heading: 'h', steps })
  test('an unfinished step naming the command in its value, title or actions holds it', () => {
    expect(onCard(card([{ title: 'Start planning', location: 'x', value: '/plan-council brief' }]), '/plan-council')).toBe(true)
    expect(onCard(card([{ title: 'Type /goal clear', location: 'x' }]), '/goal')).toBe(true)
    expect(onCard(card([{ title: 'Plan', location: 'x', clicks: ['Paste /plan-lite and press Return'] }]), '/plan-lite')).toBe(true)
  })
  test('a finished step, another command, or no card does not', () => {
    expect(onCard(card([{ title: 'Start', location: 'x', value: '/plan-council', finished: 'checked' }]), '/plan-council')).toBe(false)
    expect(onCard(card([{ title: 'Start', location: 'x', value: '/plan-council-x' }]), '/plan-council')).toBe(false)
    expect(onCard(null, '/plan-council')).toBe(false)
    expect(onCard(card([{ title: 'Shall I start /plan-council for you?', location: 'x', isQuestion: true }]), '/plan-council')).toBe(false)
  })
})
