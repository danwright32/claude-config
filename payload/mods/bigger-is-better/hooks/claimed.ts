// The jobs claimed under one offer, kept beside the passes. A subject holds one pass, and a later
// claim of Dan's is written over an earlier one whatever its offer, so the pass alone cannot say
// which jobs were ever claimed under an offer. This record can: it is kept under the offer, one job
// a subject, and no pass is written over it.
//
// Pure: the record, its reader, and the changes made to it. The store calls are in passes.ts,
// where every pass is written (keepPass), so this file imports nothing from there.
//
// A record names the format that wrote it (`v`) and is read by that format's reader and no other.
// A caller can rely on: readClaimed giving a record whole or the reason it is none; one job a
// subject; and a job with `over` having been read from a pass the store held.

import { PICKS, among, isCount, isTime, isWords } from './kept-values.ts'
import { KINDS_OF_WORK, OFFER_ID, WHAT_IT_IS_FOR, isFields, type StoredPick } from './offer-format-4.ts'

export const CLAIMED_FORMAT = 1
export const CLAIMED_PREFIX = 'claimed:'
export const claimedKey = (offer: string): string => `${CLAIMED_PREFIX}${offer}`

/**
 * One job claimed under the offer: the subject its pass was written for, with what that pass said.
 * `over` is there once another pass was written over it: when, that pass's kind, and its offer where
 * it was a claim. `ended` is there where the job's pass had ended by then.
 */
export type ClaimedJob = {
  subject: string
  at: string
  session: string
  agent: string | null
  lasting: boolean
  picked: StoredPick
  kindOfWork: (typeof KINDS_OF_WORK)[number]
  whatItIsFor: (typeof WHAT_IT_IS_FOR)[number]
  over?: { at: string; kind: string; offer?: string }
  ended?: { at: string; pr?: number }
}

export type Claimed = { v: 1; offer: string; jobs: ClaimedJob[] }

/** What a claimed pass holds that its job is kept from. passes.ts hands its own pass over as this. */
export type ClaimedPass = Omit<ClaimedJob, 'over' | 'ended'> & { offer: string; ended?: { at: string; pr?: number } }

const readJob = (x: unknown): ClaimedJob | undefined => {
  if (!isFields(x)) return undefined
  if (!isWords(x.subject) || !isTime(x.at) || !isWords(x.session) || (x.agent !== null && !isWords(x.agent)) || typeof x.lasting !== 'boolean') return undefined
  if (!among(PICKS, x.picked) || !among(KINDS_OF_WORK, x.kindOfWork) || !among(WHAT_IT_IS_FOR, x.whatItIsFor)) return undefined
  const job: ClaimedJob = { subject: x.subject, at: x.at, session: x.session, agent: x.agent as string | null, lasting: x.lasting, picked: x.picked, kindOfWork: x.kindOfWork, whatItIsFor: x.whatItIsFor }
  if (x.over !== undefined) {
    const o = isFields(x.over) ? x.over : {}
    if (!isTime(o.at) || !isWords(o.kind) || (o.offer !== undefined && (typeof o.offer !== 'string' || !OFFER_ID.test(o.offer)))) return undefined
    job.over = { at: o.at, kind: o.kind, ...(o.offer !== undefined ? { offer: o.offer as string } : {}) }
  }
  if (x.ended !== undefined) {
    const e = isFields(x.ended) ? x.ended : {}
    if (!isTime(e.at) || (e.pr !== undefined && !isCount(e.pr))) return undefined
    job.ended = { at: e.at, ...(e.pr !== undefined ? { pr: e.pr as number } : {}) }
  }
  return job
}

/** A stored value read as the record of `offer`, all of it, or why it does not read as one. */
export const readClaimed = (offer: string, kept: unknown): { claimed: Claimed } | { unread: string } => {
  if (!isFields(kept)) return { unread: 'it is not a record' }
  if (kept.v !== CLAIMED_FORMAT) return { unread: `it was written under format ${String(kept.v)}, and this version of the guard reads only format ${CLAIMED_FORMAT}` }
  if (kept.offer !== offer) return { unread: 'it is the record of another offer' }
  if (!Array.isArray(kept.jobs)) return { unread: 'it holds no list of jobs' }
  const jobs: ClaimedJob[] = []
  for (const x of kept.jobs as unknown[]) {
    const job = readJob(x)
    if (job === undefined) return { unread: 'one of its jobs does not read as one' }
    if (jobs.some(j => j.subject === job.subject)) return { unread: 'it holds one subject twice' }
    jobs.push(job)
  }
  return { claimed: { v: CLAIMED_FORMAT, offer, jobs } }
}

/** The job a claimed pass is kept as: what it holds, with no mark of being written over. */
export const jobOf = (p: Omit<ClaimedJob, 'over'>): ClaimedJob => ({
  subject: p.subject,
  at: p.at,
  session: p.session,
  agent: p.agent,
  lasting: p.lasting,
  picked: p.picked,
  kindOfWork: p.kindOfWork,
  whatItIsFor: p.whatItIsFor,
  ...(p.ended !== undefined ? { ended: { at: p.ended.at, ...(p.ended.pr !== undefined ? { pr: p.ended.pr } : {}) } } : {}),
})

const put = (jobs: readonly ClaimedJob[], job: ClaimedJob): ClaimedJob[] => (jobs.some(j => j.subject === job.subject) ? jobs.map(j => (j.subject === job.subject ? job : j)) : [...jobs, job])

/** The jobs with the claim of `pass` among them, in the place its subject had where it had one. */
export const noted = (jobs: readonly ClaimedJob[], pass: ClaimedPass): ClaimedJob[] => put(jobs, jobOf(pass))

/** The jobs with the job of `pass`, as that pass holds it, marked written over by a pass of `kind`, a claim under `offer` where it is one. */
export const writtenOver = (jobs: readonly ClaimedJob[], pass: ClaimedPass, by: { at: string; kind: string; offer?: string }): ClaimedJob[] =>
  put(jobs, { ...jobOf(pass), over: { at: by.at, kind: by.kind, ...(by.offer !== undefined ? { offer: by.offer } : {}) } })

/**
 * The jobs with the claim made at `at` for `subject` taken out, and `was`, the job the subject had
 * under this offer before that claim, back in its place. Undefined where no job of that claim is there.
 */
export const takenBack = (jobs: readonly ClaimedJob[], subject: string, at: string, was?: ClaimedJob): ClaimedJob[] | undefined => {
  if (!jobs.some(j => j.subject === subject && j.at === at && j.over === undefined)) return undefined
  return was !== undefined ? put(jobs, was) : jobs.filter(j => j.subject !== subject)
}

/**
 * The jobs with the mark a pass written at `at` put on the job of `subject` taken off. The job
 * stays, marked or not before: taking it out could lose a claim whose pass was written over after
 * all. Undefined where no job marked then is there.
 */
export const unmarked = (jobs: readonly ClaimedJob[], subject: string, at: string): ClaimedJob[] | undefined => {
  if (!jobs.some(j => j.subject === subject && j.over?.at === at)) return undefined
  return jobs.map(j => (j.subject === subject ? jobOf(j) : j))
}
