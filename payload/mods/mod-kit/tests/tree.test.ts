import { describe, expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { workingTree } from '../hooks/tree.ts'

// The git working tree a path sits in, found on the disk by its .git entry (#726): ask before
// saving needs it to tell a checkout under /tmp, whose CLAUDE.md a session there loads, from a
// scratch copy; the collision guard has its own copy until #712 moves it here.
const disk = (gits: string[]) => {
  const looked: string[] = []
  const hasGit = async (dir: string) => {
    looked.push(dir)
    return gits.includes(dir)
  }
  return { hasGit, looked }
}

describe('workingTree', () => {
  test('the nearest folder at or above the path holding a .git entry', async () => {
    const d = disk(['/tmp/repo', '/tmp'])
    expect(await workingTree('/tmp/repo/docs/CLAUDE.md', d.hasGit)).toBe('/tmp/repo')
    expect(d.looked).toEqual(['/tmp/repo/docs/CLAUDE.md', '/tmp/repo/docs', '/tmp/repo', '/tmp', '/'])
  })
  // #4469: each look is a turn of the session's one hooks worker, so a walk that asked one folder
  // after another waited behind the session's other work once per folder.
  test('every folder is asked at once, before any look is answered, so the walk waits on the disk once', async () => {
    const looked: string[] = []
    const answers: (() => void)[] = []
    const hasGit = (dir: string) => {
      looked.push(dir)
      return new Promise<boolean>(resolve => answers.push(() => resolve(dir === '/tmp/repo')))
    }
    const walk = workingTree('/tmp/repo/docs/a/b/CLAUDE.md', hasGit)
    await Promise.resolve()
    expect(looked).toEqual(['/tmp/repo/docs/a/b/CLAUDE.md', '/tmp/repo/docs/a/b', '/tmp/repo/docs/a', '/tmp/repo/docs', '/tmp/repo', '/tmp', '/'])
    for (const answer of answers) answer()
    expect(await walk).toBe('/tmp/repo')
  })
  test('a look that fails above the checkout found is not the walk\'s failure, and one below it still is', async () => {
    const hasGit = (fails: string) => async (dir: string) => {
      if (dir === fails) throw new Error(`EACCES: ${dir}`)
      return dir === '/tmp/repo'
    }
    expect(await workingTree('/tmp/repo/docs/CLAUDE.md', hasGit('/tmp'))).toBe('/tmp/repo')
    await expect(workingTree('/tmp/repo/docs/CLAUDE.md', hasGit('/tmp/repo/docs'))).rejects.toThrow('EACCES: /tmp/repo/docs')
  })
  test('a path in no checkout has none, every folder up to the root looked at once', async () => {
    const d = disk([])
    expect(await workingTree('/tmp/backup/CLAUDE.md', d.hasGit)).toBeUndefined()
    expect(d.looked).toEqual(['/tmp/backup/CLAUDE.md', '/tmp/backup', '/tmp', '/'])
  })
  test('the root itself can be the checkout', async () => {
    expect(await workingTree('/x', disk(['/']).hasGit)).toBe('/')
  })
  // Lessons review of #731: running out of looks answered "no checkout", so a save into a checkout
  // nested deeper than that under /tmp went through unasked. A walk that cannot finish is refused.
  test('a walk is bounded at 64 looks, and one that runs out before the root is refused, never answered no', async () => {
    const d = disk([])
    const deep = `/${Array.from({ length: 100 }, (_, i) => `d${i}`).join('/')}`
    await expect(workingTree(deep, d.hasGit)).rejects.toThrow(`could not tell whether ${deep} is in a checkout: it is more than 64 folders deep`)
    expect(d.looked).toHaveLength(64)
    const exact = `/${Array.from({ length: 63 }, (_, i) => `d${i}`).join('/')}`
    expect(await workingTree(exact, disk([]).hasGit)).toBeUndefined()
  })
  test('a path that is not absolute is refused by name, never walked from somewhere else', async () => {
    await expect(workingTree('repo/CLAUDE.md', disk([]).hasGit)).rejects.toThrow('a working tree is found from an absolute path, not repo/CLAUDE.md')
  })
  test('a look the disk cannot answer is a failure, never "no checkout"', async () => {
    const failing = async () => {
      throw new Error('EACCES: /tmp/locked')
    }
    await expect(workingTree('/tmp/locked/CLAUDE.md', failing)).rejects.toThrow('EACCES: /tmp/locked')
  })
})
