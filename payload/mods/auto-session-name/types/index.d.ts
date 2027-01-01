export type AutoSessionNameRecord = {
  sessionId: string
  startedAt: number
  isInteractive: boolean | null
  outcome: 'waiting' | 'named' | 'left' | 'gave-up'
  failures: number
  isDue: boolean
  knownTitle: string
  isRenamedByHand: boolean
  pendingTitle: string | null
  madeName?: string | null
  claim: { id: string; at: number } | null
  dans?: { words: string[]; imageTurns: number }
  seen?: { entry: string | null; account: string }
  replaces?: string | null
  isVerbatim?: boolean
  label?: { name: string; during: string | null } | null
  gap?: { account: string; since: number } | null
  offByHandAt?: number | null
  opened?: { account: string; at: number; count: number } | null
  byName?: { account: string; outcome: 'asked' | 'connected' | 'opened' | 'failed'; at: number; askedAt?: number; count?: number; isSaid?: boolean } | null
  typed?: { account: string; outcome: 'asked' | 'connected' | 'opened' | 'failed'; at: number; count?: number; why?: string; typedAt?: number | null; entry?: string } | null
}

declare module 'claude-code' {
  interface PluginState {
    'auto-session-name': {
      record: AutoSessionNameRecord | null
      runningTurn: string | null
      known: {
        copy: string
        turn: string | null
        calls: Record<string, { isDialog: boolean; isRunning: boolean; agentId: string | null; at: number; heardBy: string }>
        keyHolders: string[]
        isPromptCovered: boolean
        isShellMode: boolean
      } | null
      aside: { isHeld: boolean; text: string | null; clearedAt: number; before: { isHeld: boolean; text: string | null } } | null
    }
  }
}
