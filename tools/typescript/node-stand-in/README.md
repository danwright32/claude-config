# Node declarations for the tools' type check

`index.d.ts` says what node gives the TypeScript tools under `tools/`: the modules they import and
the globals they use, and no more. `tools/test-tools-type-check.sh` checks every tool against it, so
no package beside the pinned compiler has to be installed (claude-config#3866).

A tool that starts using something else of node's fails that suite with `Cannot find module` or
`does not exist on type`. Add what it uses here, with the types node's own documentation gives it.
