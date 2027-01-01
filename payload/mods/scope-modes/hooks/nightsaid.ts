export type NightLine = { key: string; says: string }

export const NIGHT_GOES_AHEAD: readonly NightLine[] = [
  { key: 'merge', says: 'a merge with green required checks, through the merge helper, where the repository allows one' },
  { key: 'database', says: 'a database change that deletes nothing, where the repository allows one (send `supabase db push --dry-run`, then the push, each as the whole of its command)' },
  { key: 'issues', says: 'issue edits and comments' },
  { key: 'runs', says: 'a rerun or workflow start, limited where the repository may not deploy' },
  { key: 'branch', says: 'deleting a merged branch' },
  { key: 'drafts', says: 'Slack drafts' },
]

export const NIGHT_REFUSED: readonly NightLine[] = [
  { key: 'message', says: 'a message to a person' },
  { key: 'force', says: 'a force push, or deleting unmerged work' },
  { key: 'secret', says: 'changing a secret' },
  { key: 'outside', says: 'deleting or pausing something in an outside service' },
  { key: 'paid', says: 'making or waking a paid database' },
  { key: 'deploy', says: 'a deploy where the repository only merges' },
  { key: 'deletes', says: 'a database change that deletes data, or that cannot be told to delete nothing' },
  { key: 'question', says: 'a question to Dan' },
]

export const NIGHT_LATEST = 'An older note or start message that says to hold a merge or a database change for Dan does not by itself mean waiting: what he said most recently decides.'

const listed = (lines: readonly NightLine[]) => lines.map(l => l.says).join('; ')

export const nightSaid = (): string => `Tonight these go ahead: ${listed(NIGHT_GOES_AHEAD)}. These are refused: ${listed(NIGHT_REFUSED)}. ${NIGHT_LATEST}`
