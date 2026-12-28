import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { ARTIFACT, ARTIFACT_ACTIONS, CLAUDE_ARTIFACTS, COPY_FILE, EDIT_VERSION, PAGE_KEEPING_TOOLS, PUBLISHING_TOOLS, PUBLISH_FILES, PUBLISH_VERSION, artifactPublishes, changes, isPublishingTool, routeOf, unlisted } from '../hooks/publishing.ts'

// The one list of publishing tools that the page check and the shape log both hook.

// Every tool a publish or a change of a page was seen to go through, or that the server's own
// words say can make one: Artifact on the work MacBook, and the claude-artifacts tools a session
// on the personal MacBook has in its place (both read on 2026-12-12, Claude Code 2.1.346).
const KNOWN_PUBLISHING = [
  'Artifact',
  'mcp__claude-artifacts__publish_version',
  'mcp__claude-artifacts__publish_files',
  'mcp__claude-artifacts__edit_version',
  'mcp__claude-artifacts__copy_file',
  'mcp__claude-artifacts__create_from_type',
  'mcp__claude-artifacts__declare_capabilities',
  'mcp__claude-artifacts__copy_asset',
  'mcp__claude-artifacts__upload_asset',
  'mcp__claude-artifacts__delete_asset',
  'mcp__claude-artifacts__delete_artifact',
]

// Every tool of the claude-artifacts server a session on the personal MacBook was handed on
// 2026-12-12, by name, and Claude Code's own four Artifact tools as its types name them.
const SEEN = [
  'Artifact',
  'ArtifactCheck',
  'ArtifactComments',
  'ArtifactData',
  ...'copy_asset copy_file create_from_type db_get db_list db_profiles db_query db_rules_get db_str_replace db_usage db_whoami db_write declare_capabilities delete_artifact delete_asset describe_capabilities describe_type edit_version get_artifact guide list_artifacts list_assets list_files list_types pin_artifact publish_files publish_version read_all_comments read_artifact read_asset read_comments read_declaration read_file read_shared_artifact reply_comment reply_shared_comment resolve_comment unpin_artifact unwatch upload_asset watch'
    .split(' ')
    .map(name => `mcp__claude-artifacts__${name}`),
]

test('every known publishing tool is in the list both features hook, each once', () => {
  for (const tool of KNOWN_PUBLISHING) expect(PUBLISHING_TOOLS.filter(t => t === tool)).toEqual([tool])
  expect(new Set(PUBLISHING_TOOLS).size).toBe(PUBLISHING_TOOLS.length)
  expect([ARTIFACT, PUBLISH_VERSION, PUBLISH_FILES, EDIT_VERSION, COPY_FILE]).toEqual(KNOWN_PUBLISHING.slice(0, 5))
})

test('every tool of either family seen in a session stands in exactly one of the two lists, so none is left unjudged', () => {
  for (const tool of SEEN) expect([tool, isPublishingTool(tool), PAGE_KEEPING_TOOLS.includes(tool)].filter(v => v !== false)).toHaveLength(2)
  expect(unlisted(SEEN)).toEqual([])
  expect(SEEN).toHaveLength(45)
})

test('a tool of either family that stands in neither list is named as unlisted, and a tool of neither family is not', () => {
  expect(unlisted([...SEEN, 'mcp__claude-artifacts__publish_folder', 'ArtifactShare', 'Bash', 'mcp__other__publish_version', 'Artifactory'])).toEqual(['mcp__claude-artifacts__publish_folder', 'ArtifactShare'])
  expect(CLAUDE_ARTIFACTS).toBe('mcp__claude-artifacts__')
})

test('an Artifact call that reads, lists, opens or pins changes no page, and every other call of a publishing tool may', () => {
  for (const action of ['read', 'list', 'open', 'pin', 'unpin', 'quickstart']) expect(changes('Artifact', { action })).toBe(false)
  for (const action of ['publish', 'delete', 'share', 7, null]) expect(changes('Artifact', { action })).toBe(true)
  expect(changes('Artifact', {})).toBe(true)
  // A word of that kind sent to another tool is no action of its: every call of such a tool may change a page.
  for (const tool of KNOWN_PUBLISHING.slice(1)) expect(changes(tool, { action: 'read' })).toBe(true)
  expect([...ARTIFACT_ACTIONS].sort()).toEqual(['delete', 'list', 'open', 'pin', 'publish', 'quickstart', 'read', 'unpin'])
  expect(artifactPublishes({})).toBe(true)
  expect(artifactPublishes({ action: 'publish' })).toBe(true)
  expect(artifactPublishes({ action: 'open' })).toBe(false)
})

test('the page is published with Artifact where a session has it, else as text, else from a file, and with nothing where it has none', () => {
  expect(routeOf(['Bash', 'Artifact', 'mcp__claude-artifacts__publish_version'])).toBe('Artifact')
  expect(routeOf(['mcp__claude-artifacts__publish_files', 'mcp__claude-artifacts__publish_version'])).toBe('mcp__claude-artifacts__publish_version')
  expect(routeOf(['mcp__claude-artifacts__publish_files', 'Read'])).toBe('mcp__claude-artifacts__publish_files')
  expect(routeOf(['Bash', 'Read', 'mcp__claude-artifacts__read_artifact'])).toBeUndefined()
  expect(routeOf([])).toBeUndefined()
})
