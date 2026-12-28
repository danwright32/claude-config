# Node declarations for the tools' type check

`index.d.ts` says what node gives the TypeScript tools under `tools/`: the modules they import and
the globals they use, and no more. `tools/test-tools-type-check.sh` checks every tool against it, so
no package beside the pinned compiler has to be installed (claude-config#3866).

A tool that starts using something else of node's fails that suite: a new global with `Cannot find
name`, a new import from a module already here with `has no exported member`, a new module with
`Cannot find module` or `Cannot find name 'node:...'`, and a new member with `does not exist on
type`. Add what it uses here, with the types node's own documentation gives it.
