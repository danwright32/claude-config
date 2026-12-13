// The publishing tools: every tool a session may have that puts a page on claude.ai or changes an
// artifact that is there. Which of them a session has differs by Mac and account, never by what
// the guard does, so the page check (published.ts) and the shape log (artifact-shapes.ts) both hook
// every tool of this one list, and a tool named differently somewhere is put right here alone.
//
// Pure. A caller can rely on: every name the guard knows of the Artifact tools and of the
// claude-artifacts server standing in exactly one of the two lists below, which
// tests/publishing.test.ts holds; and `unlisted` naming any tool of either family that stands in
// neither, which is a tool nothing here checks.

/** Claude Code's own tool for artifacts, where a session has it. */
export const ARTIFACT = 'Artifact'
/** What every tool of the claude-artifacts server is named from, where a session has those in place of Artifact. */
export const CLAUDE_ARTIFACTS = 'mcp__claude-artifacts__'
const served = <N extends string>(name: N): `${typeof CLAUDE_ARTIFACTS}${N}` => `${CLAUDE_ARTIFACTS}${name}`
/** A publishing tool by the name a hook is registered on: Artifact, or a tool of the server. */
export type PublishingTool = typeof ARTIFACT | `${typeof CLAUDE_ARTIFACTS}${string}`
/**
 * The type a hook on any tool of the list is registered under. A hook here reads a call by its
 * keys and never by its tool's own types, and one registration cannot be typed for a tool that
 * is one of several, so each is registered as a tool of the server is.
 */
export type Hooked = `${typeof CLAUDE_ARTIFACTS}${string}`

/** Publishes a page handed over as text. */
export const PUBLISH_VERSION = served('publish_version')
/** Publishes a page from files on disk. */
export const PUBLISH_FILES = served('publish_files')
/** Changes a published page by replacing text in it. */
export const EDIT_VERSION = served('edit_version')
/** Copies published files from one artifact into another. */
export const COPY_FILE = served('copy_file')
/** Deletes an artifact whole. The client asks the person to confirm each one. */
export const DELETE_ARTIFACT = served('delete_artifact')

/**
 * Every tool that can put a page up or change an artifact that is there: publish one, edit one,
 * copy files or assets between two, make one from another, set what one may use, add to one or
 * take from it, and delete one.
 */
export const PUBLISHING_TOOLS: readonly PublishingTool[] = [
  ARTIFACT,
  PUBLISH_VERSION,
  PUBLISH_FILES,
  EDIT_VERSION,
  COPY_FILE,
  served('create_from_type'),
  served('declare_capabilities'),
  served('copy_asset'),
  served('upload_asset'),
  served('delete_asset'),
  DELETE_ARTIFACT,
]

/**
 * Every other tool of the two families the guard knows: each reads, lists, pins, watches, answers
 * a comment, or writes the data of a page that keeps a store. None changes a page, and the guard's
 * page keeps no store (setting one up on it is declare_capabilities, which is refused).
 */
export const PAGE_KEEPING_TOOLS: readonly string[] = [
  'ArtifactCheck',
  'ArtifactComments',
  'ArtifactData',
  ...[
    'db_get',
    'db_list',
    'db_profiles',
    'db_query',
    'db_rules_get',
    'db_str_replace',
    'db_usage',
    'db_whoami',
    'db_write',
    'describe_capabilities',
    'describe_type',
    'get_artifact',
    'guide',
    'list_artifacts',
    'list_assets',
    'list_files',
    'list_types',
    'pin_artifact',
    'read_all_comments',
    'read_artifact',
    'read_asset',
    'read_comments',
    'read_declaration',
    'read_file',
    'read_shared_artifact',
    'reply_comment',
    'reply_shared_comment',
    'resolve_comment',
    'unpin_artifact',
    'unwatch',
    'watch',
  ].map(served),
]

/** Whether `name` is a tool of PUBLISHING_TOOLS. */
export const isPublishingTool = (name: string): name is PublishingTool => (PUBLISHING_TOOLS as readonly string[]).includes(name)

/** The Artifact tool's own words for `action`. A call with none is a publish. */
export const ARTIFACT_ACTIONS = ['publish', 'read', 'list', 'delete', 'open', 'pin', 'unpin', 'quickstart'] as const
// The actions of the Artifact tool that leave every page as it is.
const ARTIFACT_KEEPS: readonly string[] = ['read', 'list', 'open', 'pin', 'unpin', 'quickstart']

/** Whether a call of a publishing tool can put a page up or change one: every call but an Artifact call whose action only reads, lists, opens or pins. */
export const changes = (tool: string, input: Record<string, unknown>): boolean => tool !== ARTIFACT || typeof input.action !== 'string' || !ARTIFACT_KEEPS.includes(input.action)

/** Whether a call deletes an artifact whole, by either family's tool: taking an asset from one is a change to it, and is no such call. */
export const deletes = (tool: string, input: Record<string, unknown>): boolean => tool === DELETE_ARTIFACT || (tool === ARTIFACT && input.action === 'delete')

/** Whether an Artifact call publishes: the tool reads a call with no action as a publish. */
export const artifactPublishes = (input: Record<string, unknown>): boolean => input.action === undefined || input.action === 'publish'

/** The tools among `names` that belong to either family, the Artifact tools or the claude-artifacts server's. */
export const ofFamilies = (names: readonly string[]): string[] => names.filter(n => n.startsWith(CLAUDE_ARTIFACTS) || /^Artifact(?![a-z])/.test(n))

/** The tools among `names` that belong to either family and stand in neither list: tools a session has that nothing here checks. */
export const unlisted = (names: readonly string[]): string[] => ofFamilies(names).filter(n => !isPublishingTool(n) && !PAGE_KEEPING_TOOLS.includes(n))

/** The two forms of the guard's page: as the Artifact tool takes a file, and as one whole document. */
export type PageForm = 'artifact' | 'document'
/** The form of the guard's page a tool publishes: Artifact its own, and every other tool a whole document. */
export const formFor = (tool: string): PageForm => (tool === ARTIFACT ? 'artifact' : 'document')

/**
 * The tool a session with the tools `names` publishes the guard's page with: Artifact where it has
 * one, else the tool that takes a page as text, else the one that takes it from a file; undefined
 * where it has none of the three, which is a session that can publish no page.
 */
export const routeOf = (names: readonly string[]): string | undefined => [ARTIFACT, PUBLISH_VERSION, PUBLISH_FILES].find(tool => names.includes(tool))
