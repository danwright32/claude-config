// Claude Code's /usage report read into the board's windows, pure. A lookup runs Claude Code with
// `/usage` and stream-json output, and its assistant event carries usage_report.rate_limits.limits[],
// each row {kind, group, percent, resets_at, scope, severity, is_active}. A row is placed only by
// its whole kind (and, for a scoped weekly limit, its model's whole name); anything else is recorded
// as a problem and fills no window, so a new kind of limit is never read as a known one.

/** A window the board shows. */
export type UsageWindow = 'five' | 'week' | 'fable'
export type UsageLimit = { used: number; resetsAt: number | null }
export type UsageReport = { limits: Partial<Record<UsageWindow, UsageLimit>>; problems: string[] }

const KIND: Readonly<Record<string, UsageWindow>> = { session: 'five', weekly_all: 'week' }
const SCOPED_KIND = 'weekly_scoped'
const SCOPED_MODEL: Readonly<Record<string, UsageWindow>> = { Fable: 'fable' }

const own = (o: object, k: string) => Object.prototype.hasOwnProperty.call(o, k)
const isObject = (v: unknown): v is Record<string, unknown> => !!v && typeof v === 'object' && !Array.isArray(v)

const eventsIn = (text: string): Record<string, unknown>[] =>
  text.split('\n').flatMap(line => {
    if (!line.trim()) return []
    try {
      const event: unknown = JSON.parse(line)
      return isObject(event) ? [event] : []
    } catch {
      return []
    }
  })

export const streamErrorOf = (text: string): string | undefined => {
  const failed = eventsIn(text).filter(e => e.type === 'result' && e.is_error === true).pop()
  if (!failed) return undefined
  const { result, errors } = failed
  const words = typeof result === 'string' ? result : Array.isArray(errors) ? errors.filter(e => typeof e === 'string').join('; ') : ''
  return words.trim().replace(/\s+/g, ' ') || undefined
}

export const usageReportOf = (text: string): { ok: true; value: UsageReport } | { ok: false; why: string } => {
  const reports = eventsIn(text).flatMap(e => (e.type === 'assistant' && own(e, 'usage_report') ? [e.usage_report] : []))
  if (reports.length === 0) return { ok: false, why: 'the output holds no usage report' }
  if (reports.length > 1) return { ok: false, why: `the output holds ${reports.length} usage reports, so which one is current cannot be told` }
  const report = reports[0]
  const rows = isObject(report) && isObject(report.rate_limits) ? report.rate_limits.limits : undefined
  if (!Array.isArray(rows)) return { ok: false, why: 'the usage report has no list of limits' }

  const problems: string[] = []
  const found = new Map<UsageWindow, UsageLimit[]>()
  for (const r of rows) {
    const kind = isObject(r) ? r.kind : undefined
    if (!isObject(r) || typeof kind !== 'string') {
      problems.push('the report has a limit with no kind, so it is not shown')
      continue
    }
    let window: UsageWindow | undefined
    if (own(KIND, kind)) window = KIND[kind]
    else if (kind === SCOPED_KIND) {
      const scope = r.scope
      const model = isObject(scope) && isObject(scope.model) ? scope.model.display_name : undefined
      if (typeof model !== 'string') {
        problems.push('the report has a weekly limit for a model it does not name, so it is not shown')
        continue
      }
      if (!own(SCOPED_MODEL, model)) {
        problems.push(`the report has a weekly limit for the model "${model}", which the board does not show`)
        continue
      }
      window = SCOPED_MODEL[model]
    } else {
      problems.push(`the report has a limit of kind "${kind}", which the board does not know, so it is not shown`)
      continue
    }
    if (window === undefined) continue
    const percent = r.percent
    if (typeof percent !== 'number' || !Number.isFinite(percent) || percent < 0 || percent > 100) {
      problems.push(`the ${kind} limit has a percent that is not a number from 0 to 100`)
      continue
    }
    const at = r.resets_at
    const resetsAt = at === null || at === undefined ? null : typeof at === 'string' ? Date.parse(at) : Number.NaN
    if (resetsAt !== null && !Number.isFinite(resetsAt)) {
      problems.push(`the ${kind} limit has a reset time that is not a time`)
      continue
    }
    found.set(window, [...(found.get(window) ?? []), { used: percent, resetsAt }])
  }
  const limits: Partial<Record<UsageWindow, UsageLimit>> = {}
  for (const [window, given] of found) {
    if (given.length > 1) problems.push(`the report gives the ${window} window twice, so neither figure is used`)
    else limits[window] = given[0]
  }
  return { ok: true, value: { limits, problems } }
}
