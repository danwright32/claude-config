/**
 * Whether this session has nobody at the prompt, from its start's `isInteractive`; null until a
 * start has said. In $.state so a reload of the mod keeps it, and written on every record line.
 */
export type BiggerIsBetterHeadless = boolean | null

declare module 'claude-code' {
  interface PluginState {
    // One key to a line, so a feature that keeps state adds its own line and edits no other.
    'bigger-is-better': {
      headless: BiggerIsBetterHeadless
    }
  }
}
