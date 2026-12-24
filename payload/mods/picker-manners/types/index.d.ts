/** Whether Dan has next issue pickers off for this session; /pickers on brings them back. */
export type PickerMannersQuiet = boolean

/** What Dan typed in this session, newest last, for a question that quotes him. */
export type PickerMannersSaid = readonly string[]
/** Whether an interview he asked for is running, so every question of it is put to him. */
export type PickerMannersInterview = boolean

declare module 'claude-code' {
  interface PluginState {
    /** In $.state so a reload keeps it. */
    'picker-manners': { quiet: PickerMannersQuiet; said: PickerMannersSaid; interview: PickerMannersInterview }
  }
}
