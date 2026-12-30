/** Whether Dan has next issue pickers off for this session; /pickers on brings them back. */
export type PickerMannersQuiet = boolean

export type PickerMannersSaid = readonly string[]
export type PickerMannersQuoted = readonly { quote: string; question: string }[]
export type PickerMannersToolSaid = readonly string[]
export type PickerMannersInterview = boolean
export type PickerMannersInterviewAt = number

declare module 'claude-code' {
  interface PluginState {
    /** In $.state so a reload keeps it. */
    'picker-manners': { quiet: PickerMannersQuiet; said: PickerMannersSaid; quoted: PickerMannersQuoted; toolSaid: PickerMannersToolSaid; interview: PickerMannersInterview; interviewAt: PickerMannersInterviewAt }
  }
}
