export const COMMAND_TOOLS: Readonly<Record<string, string>> = { Bash: 'command', Monitor: 'command' }

const fieldOf = (tool: string): string | undefined => (Object.hasOwn(COMMAND_TOOLS, tool) ? COMMAND_TOOLS[tool] : undefined)

export const commandOf = (tool: string, input: Record<string, unknown>): string => {
  const field = fieldOf(tool)
  return field === undefined ? '' : String(input[field] ?? '')
}

export const runsCommand = (tool: string, input: Record<string, unknown>): boolean => tool === 'Bash' || commandOf(tool, input).trim() !== ''
