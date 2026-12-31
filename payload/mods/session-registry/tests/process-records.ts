type Held = string | { sessionId?: string; session?: string; procStart?: 'ITS OWN' | 'ANOTHER' }
export type ProcessRecordCase = {
  what: string
  asker: string | null
  stamped: string[]
  folder: Record<string, Held> | null
  quiet: 'open' | 'unknown' | 'gone'
  why: string
}

export const PROCESS_RECORD_CASES: ProcessRecordCase[] = [
  {
    "what": "the asking session is recorded and the quiet one is not",
    "asker": "asker", "stamped": ["asker"],
    "folder": { "RUNNING-1.json": { "sessionId": "asker", "procStart": "ITS OWN" } },
    "quiet": "gone", "why": ""
  },
  {
    "what": "both are recorded and running",
    "asker": "asker", "stamped": ["asker"],
    "folder": { "RUNNING-1.json": { "sessionId": "asker", "procStart": "ITS OWN" }, "RUNNING-2.json": { "sessionId": "quiet", "procStart": "ITS OWN" } },
    "quiet": "open", "why": ""
  },
  {
    "what": "the folder is there and empty",
    "asker": "asker", "stamped": [],
    "folder": {},
    "quiet": "unknown", "why": "name no running process for session asker, which is the one asking"
  },
  {
    "what": "the records have taken another file name",
    "asker": "asker", "stamped": ["asker"],
    "folder": { "asker.json": { "sessionId": "asker", "procStart": "ITS OWN" }, "session-RUNNING-2.json": { "sessionId": "quiet", "procStart": "ITS OWN" }, "RUNNING-1.0a1b.key": "0a1b" },
    "quiet": "unknown", "why": "name no running process for session asker, which is the one asking"
  },
  {
    "what": "another session is still recorded and the asking one is not",
    "asker": "asker", "stamped": ["asker"],
    "folder": { "RUNNING-1.json": { "sessionId": "older", "procStart": "ITS OWN" } },
    "quiet": "unknown", "why": "name no running process for session asker, which is the one asking"
  },
  {
    "what": "the asking session's record gives its start in a form that no longer matches ps",
    "asker": "asker", "stamped": ["asker"],
    "folder": { "RUNNING-1.json": { "sessionId": "asker", "procStart": "ANOTHER" }, "RUNNING-2.json": { "sessionId": "quiet", "procStart": "ANOTHER" } },
    "quiet": "unknown", "why": "name no running process for session asker, which is the one asking"
  },
  {
    "what": "the asking session's only record is of a process that ended",
    "asker": "asker", "stamped": ["asker"],
    "folder": { "ENDED.json": { "sessionId": "asker", "procStart": "ITS OWN" } },
    "quiet": "unknown", "why": "name no running process for session asker, which is the one asking"
  },
  {
    "what": "the quiet session is recorded and running though the asking one is not",
    "asker": "asker", "stamped": ["asker"],
    "folder": { "RUNNING-2.json": { "sessionId": "quiet", "procStart": "ITS OWN" } },
    "quiet": "open", "why": ""
  },
  {
    "what": "a running process's record holds its session under another key",
    "asker": "asker", "stamped": ["asker"],
    "folder": { "RUNNING-1.json": { "session": "asker", "procStart": "ITS OWN" } },
    "quiet": "unknown", "why": "names no session"
  },
  {
    "what": "the asking session is recorded and a session stamped just now is not",
    "asker": "asker", "stamped": ["asker", "newer"],
    "folder": { "RUNNING-1.json": { "sessionId": "asker", "procStart": "ITS OWN" } },
    "quiet": "unknown", "why": "name no running process for session newer, which the session registry saw within the last 5 minutes"
  },
  {
    "what": "no session asks, none was stamped lately and the folder is empty",
    "asker": null, "stamped": [],
    "folder": {},
    "quiet": "gone", "why": ""
  },
  {
    "what": "no session asks and one stamped just now is not recorded",
    "asker": null, "stamped": ["busy"],
    "folder": {},
    "quiet": "unknown", "why": "name no running process for session busy, which the session registry saw within the last 5 minutes"
  },
  {
    "what": "no session asks and the one stamped just now is recorded",
    "asker": null, "stamped": ["busy"],
    "folder": { "RUNNING-1.json": { "sessionId": "busy" } },
    "quiet": "gone", "why": ""
  },
  {
    "what": "no session asks and the one stamped just now was killed, its record left behind",
    "asker": null, "stamped": ["busy"],
    "folder": { "ENDED.json": { "sessionId": "busy", "procStart": "ITS OWN" } },
    "quiet": "gone", "why": ""
  },
  {
    "what": "no session asks and the one stamped just now has a record whose start does not match ps",
    "asker": null, "stamped": ["busy"],
    "folder": { "RUNNING-1.json": { "sessionId": "busy", "procStart": "ANOTHER" } },
    "quiet": "unknown", "why": "name no running process for session busy, which the session registry saw within the last 5 minutes"
  },
  {
    "what": "no session asks and there is no folder",
    "asker": null, "stamped": [],
    "folder": null,
    "quiet": "unknown", "why": "could not be"
  }
]
