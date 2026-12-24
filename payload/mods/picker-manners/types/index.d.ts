/** Whether Dan has next issue pickers off for this session; /pickers on brings them back. */
export type PickerMannersQuiet = boolean

export type PickerMannersSaid = readonly string[]
export type PickerMannersInterview = boolean

declare module 'claude-code' {
  interface PluginState {
    /** In $.state so a reload keeps it. */
    'picker-manners': { quiet: PickerMannersQuiet; said: PickerMannersSaid; interview: PickerMannersInterview }
  }
}
