// The git working tree a path sits in (#726, from the collision guard's own reading in #700): the
// nearest folder at or above it holding a .git entry, a folder or the file a linked worktree or
// submodule has. Asked of the disk through `hasGit`, never of git, and bounded so no path costs
// more than WALK_LIMIT looks. Every folder is asked at once and the nearest one holding an entry is
// the answer: each look is a turn of the session's one hooks worker, so a walk asking one folder
// after another waits behind the session's other work once per folder (#4469). A look the disk
// cannot answer, at or below the checkout found, is thrown, never taken for "no checkout", since a
// reader deciding what a write may do must not decide on a guess; so is a walk that runs out of
// looks before the root (lessons review of #731), which has not looked.

const WALK_LIMIT = 64

export const workingTree = async (path: string, hasGit: (dir: string) => Promise<boolean>): Promise<string | undefined> => {
  if (!path.startsWith('/')) throw new Error(`a working tree is found from an absolute path, not ${path}`)
  const dirs: string[] = []
  let dir = path.replace(/\/+$/, '') || '/'
  let reachesRoot = false
  while (dirs.length < WALK_LIMIT && !reachesRoot) {
    dirs.push(dir)
    reachesRoot = dir === '/'
    dir = dir.slice(0, dir.lastIndexOf('/')) || '/'
  }
  const looks = await Promise.allSettled(dirs.map(async d => hasGit(d)))
  for (const [i, look] of looks.entries()) {
    if (look.status === 'rejected') throw look.reason
    if (look.value) return dirs[i]
  }
  if (reachesRoot) return undefined
  throw new Error(`could not tell whether ${path} is in a checkout: it is more than ${WALK_LIMIT} folders deep`)
}
