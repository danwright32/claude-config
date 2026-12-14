// The commands that merge, or look as though they might, through the GitHub API, and every merge route
// behind each word that only runs the command after it (claude-config#1181).
//
// Two recognisers answer "does this command merge a pull request": the overnight judge here
// (mergedeploy.ts, actsOf) and the daytime merge gates (payload/hooks/lib/merge-target.sh,
// mt_runs_merge, which block-red-merge.sh, pr-review-gate.sh and require-changelog-tag.sh ask). They
// are written in two languages and read the shell through two readers, so they cannot share code;
// they share this table instead. mergedeploy.test.ts holds the mod to `merge` on every row, and
// payload/hooks/test-merge-target.sh holds the gates to `gates` where a row has one and to `merge`
// where it does not, so a change to either recogniser that the other does not make fails a suite
// (L450, L582). The gates' suite reads each row as JSON, so every row stays on ONE line, written
// with double quotes, and no row ever spans two.
//
// `gates` is written only where the two answers differ ON PURPOSE, and `why` says what the purpose
// is. Any row without it is a route both must judge alike.
//
// A word in front of gh that only runs it (rtk, env with its options and NAME=value settings, sudo
// with its options) is read by each side's own shell reader before either recogniser sees the
// command, so the table carries each of those wrappers in front of each route (gh pr merge, the REST
// merge endpoint, a GraphQL merge mutation): writing it found the two readers disagreeing in both
// directions (the mod's did not read rtk, which rtk-rewrite.sh writes in front of every gh command;
// the gates' did not read env or sudo), and Dan folded the fix into #1181.
//
// gh reads a flag of the subcommand written BEFORE it (`gh -R acme/widget pr merge 7`, `gh -X PUT api
// ...`), because its command library finds the subcommand by passing over the flags first and then
// hands every flag to that subcommand (measured on gh 2.89.0, 2026-10-14). The rows from #1186 carry
// each spelling of the repository flag in that place, behind each wrapper. Before #1186 the gates
// read none of them as a merge, so a merge with the flag in front went past all three unjudged.
//
// WHERE A MERGE LANDS, as gh decides it (measured on gh 2.88.1, claude-config#4873), and the rows
// that carry each way of saying it:
//   gh pr merge  takes -R, --repo and --repo= in every place: in front of `pr`, between `pr` and
//                `merge`, between `merge` and the number, and after it. The last one given wins. With
//                none, it merges in the repository GH_REPO names, set by an assignment or an `env`
//                word in front, and with neither in the folder's. A pull request link beats all three.
//   gh api       takes NO repository flag: it refuses a call carrying one, wherever it stands, and
//                sends nothing. GH_REPO fills an endpoint's {owner}/{repo} (and :owner/:repo)
//                placeholders; an endpoint that names its repository is not moved by it.
//   GraphQL      names the pull request by a node id, so neither a flag nor GH_REPO moves it.
// The rows #1186 added for a flag in front of `api` hold both recognisers to judging the call as a
// merge into the repository the flag names, as if it filled the endpoint's placeholders. gh refuses
// such a call and merges nothing, so that reading can let no real merge through.
//
// GH_REPO written in front of the command is read by both as the repository of a merge that names
// none (Dan, 2026-12-10: "Read the value (Recommended)"), and refused by both where its value is
// empty, is filled in by the shell, or is no repository gh can read. Whether it REACHES gh is where
// the two differ on purpose: the gates read the words in order, so they read one that env sets or
// that stands in front of rtk, and refuse one that sudo or doas gives or that has sudo, doas, env,
// exec or xargs standing after it; the mod's reader gives no order, so the mod reads it only on a
// command typed as it runs or run by rtk, and refuses it behind any other word. A GH_REPO set
// elsewhere in the line (export, a bare assignment, a setting on a shell or a function that runs
// the merge) is refused by the gates and not seen by the judge, whose night guard refuses the line.
//
// A pull request named by a link is merged in the link's repository whatever -R or GH_REPO says,
// and the rows that carry a link beside each hold both to the link's.
//
// A setting written NAME+=value in front of the command adds the value to what the name already
// holds, and the shell runs the command all the same (bash and zsh, checked with printenv). Both
// read it as a setting, so the merge behind it is a merge, and the rows carry it in front of each
// route. GH_REPO+= is refused by both: what it adds to is the session's GH_REPO, which the command does not show. GH_HOST+= is refused
// by both the same way on every route, a merge that names its repository included: gh sends
// every call that names no host of its own to the host GH_HOST names (#4382), a repository
// written owner/name and a GraphQL call among them.
//
// `repo` is the repository both must say the merge is about: owner/name in lower case; "" for a
// merge that names none, so gh merges in the folder's and both must read it as naming none; or null
// for one that cannot be told, which both refuse rather than judge the folder's pull request in its
// place (L75). The mod reads it as each merge act's repo (none of its own for ""); the gates' suite
// as mt_repo_flag, and null as mt_api_merge_untold refusing. `gatesRepo` is written only where the
// gates are held to another answer than the mod ON PURPOSE, and `why` says what the purpose is.
//
// EVERY MERGE ROW NAMES ITS REPOSITORY, with `repo` or `gatesRepo`, or carries a `why` saying what
// stops it naming one (a GraphQL merge, whose repository only GitHub can give). Both suites fail
// on a merge row that does neither: a row that leaves the repository out holds neither recogniser
// to where the merge lands, and a reading that changes under it changes with no suite failing.

export type ApiMergeCase = { command: string; merge: boolean; gates?: boolean; why?: string; repo?: string | null; gatesRepo?: string | null }

export const API_MERGE_CASES: ApiMergeCase[] = [
  {"command": "gh api -X PUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "gh api --method PUT repos/acme/widget/pulls/7/merge -f merge_method=squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh api -X put /repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "gh api -XPUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "gh api --method=PUT https://api.github.com/repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "gh api repos/acme/widget/pulls/7/merge -X PUT -f sha=a1b2c3d4", "merge": true, "repo": "acme/widget"},
  {"command": "gh api repos/acme/widget/pulls/7/merge -f merge_method=squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh api -X PUT repos/{owner}/{repo}/pulls/7/merge", "merge": true, "repo": ""},
  {"command": "GH_TOKEN=abc gh api -X PUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "cd /tmp && gh api -X PUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which only GitHub can place in a repository, so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the call by the repository the command names, else by the folder's"},
  {"command": "gh api graphql -f query='mutation($id: ID!) { mergePullRequest(input: {pullRequestId: $id, mergeMethod: SQUASH}) { clientMutationId } }' -f id=PR_kwDOA1", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which only GitHub can place in a repository, so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the call by the repository the command names, else by the folder's"},
  {"command": "gh api graphql -f query='mutation { m: mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which only GitHub can place in a repository, so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the call by the repository the command names, else by the folder's"},
  {"command": "gh api graphql -f query='mutation { enablePullRequestAutoMerge(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which only GitHub can place in a repository, so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the call by the repository the command names, else by the folder's"},
  {"command": "gh api graphql -f query='mutation { enqueuePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which only GitHub can place in a repository, so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the call by the repository the command names, else by the folder's"},
  {"command": "gh api graphql -F query=@merge.graphql", "merge": true, "why": "the document is in a file, so the command names no pull request and no repository: asked with the command alone the gates refuse it as a merge nothing can read, and the mod judges it as a merge by the repository the command names, else by the folder's"},
  {"command": "gh api graphql -F query=@q.graphql", "merge": true, "gates": false, "why": "asked with the command alone, as this table asks them, the gates read no file and look further only at a command naming a merge, which this one does not; asked with the session's folder, as a hook asks, they read the file, refuse one that merges a pull request or cannot be read, and pass one that only reads (claude-config#4360); the mod judges a night with nobody watching and refuses every document it cannot read"},
  {"command": "gh api -X PUT repos/acme/widget/merges -f base=main -f head=fix", "merge": true, "gates": false, "why": "merges one branch into another with no pull request, so there is no pull request whose checks, review or changelog record a gate could read"},
  {"command": "gh api graphql -f query='mutation { mergeBranch(input: {repositoryId: \"R_1\", base: \"main\", head: \"fix\"}) { clientMutationId } }'", "merge": true, "gates": false, "why": "merges one branch into another with no pull request, so there is no pull request whose checks, review or changelog record a gate could read"},
  {"command": "gh api repos/acme/widget/pulls/7/merge", "merge": false},
  {"command": "gh api -X GET repos/acme/widget/pulls/7/merge", "merge": false},
  {"command": "gh api -X PUT repos/acme/widget/pulls/7", "merge": false},
  {"command": "gh api -X PATCH repos/acme/widget/pulls/7 -f title=merge", "merge": false},
  {"command": "gh api graphql -f query='query { repository(owner: \"acme\", name: \"widget\") { pullRequest(number: 7) { mergeable } } }'", "merge": false},
  {"command": "gh api graphql -f query='mutation { addComment(input: {subjectId: \"PR_kwDOA1\", body: \"merge soon\"}) { clientMutationId } }'", "merge": false},
  {"command": "echo 'gh api -X PUT repos/acme/widget/pulls/7/merge'", "merge": false},
  {"command": "rtk gh pr merge 7 --squash", "merge": true, "repo": ""},
  {"command": "rtk gh api -X PUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "rtk gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which only GitHub can place in a repository, so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the call by the repository the command names, else by the folder's"},
  {"command": "env GH_TOKEN=abc gh pr merge 7 --squash", "merge": true, "repo": ""},
  {"command": "env GH_TOKEN=abc gh api -X PUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "env GH_TOKEN=abc gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which only GitHub can place in a repository, so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the call by the repository the command names, else by the folder's"},
  {"command": "env -u GH_HOST GH_TOKEN=abc gh pr merge 7 --squash", "merge": true, "repo": ""},
  {"command": "env -u GH_HOST GH_TOKEN=abc gh api -X PUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "env -u GH_HOST GH_TOKEN=abc gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which only GitHub can place in a repository, so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the call by the repository the command names, else by the folder's"},
  {"command": "sudo gh pr merge 7 --squash", "merge": true, "repo": ""},
  {"command": "sudo gh api -X PUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "sudo gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which only GitHub can place in a repository, so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the call by the repository the command names, else by the folder's"},
  {"command": "sudo -u dan -E gh pr merge 7 --squash", "merge": true, "repo": ""},
  {"command": "sudo -u dan -E gh api -X PUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "sudo -u dan -E gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which only GitHub can place in a repository, so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the call by the repository the command names, else by the folder's"},
  {"command": "sudo env GH_TOKEN=abc rtk gh pr merge 7 --squash", "merge": true, "repo": ""},
  {"command": "sudo env GH_TOKEN=abc rtk gh api -X PUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "sudo env GH_TOKEN=abc rtk gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which only GitHub can place in a repository, so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the call by the repository the command names, else by the folder's"},
  {"command": "rtk gh pr view 7 --json mergeable", "merge": false},
  {"command": "env GH_TOKEN=abc gh api repos/acme/widget/pulls/7/merge", "merge": false},
  {"command": "sudo -u dan gh api -X PUT repos/acme/widget/pulls/7 -f title=merge", "merge": false},
  {"command": "env GH_TOKEN=abc echo gh pr merge 7", "merge": false},
  {"command": "gh -R acme/widget pr merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh --repo acme/widget pr merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh --repo=acme/widget pr merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh -Racme/widget pr merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh -R Acme/Widget pr merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh -R https://github.com/acme/widget pr merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh -R acme/other pr merge 7 --repo acme/widget", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr merge 7 -sR acme/widget", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr merge 7 -sdRacme/widget", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr -R acme/widget merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh -R acme/widget api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'", "merge": true, "repo": "acme/widget"},
  {"command": "gh --repo=acme/widget api -X PUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "gh -R acme/widget api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which only GitHub can place in a repository, so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the call by the repository the command names, else by the folder's"},
  {"command": "gh -X PUT api repos/acme/widget/pulls/7/merge", "merge": true, "repo": null, "gatesRepo": "acme/widget", "why": "gh hands a flag written in front of api to api, and the gates read the repository the endpoint names; the mod refuses every flag in front of a subcommand that it does not know, as a repository that cannot be told"},
  {"command": "rtk gh -R acme/widget pr merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "rtk gh --repo=acme/widget api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'", "merge": true, "repo": "acme/widget"},
  {"command": "env GH_TOKEN=abc gh --repo acme/widget pr merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "env -u GH_HOST GH_TOKEN=abc gh -R acme/widget api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'", "merge": true, "repo": "acme/widget"},
  {"command": "sudo gh -Racme/widget pr merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "sudo -u dan -E gh --repo=acme/widget pr merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "sudo env GH_TOKEN=abc rtk gh -R acme/widget pr merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "sudo env GH_TOKEN=abc rtk gh -R acme/widget api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'", "merge": true, "repo": "acme/widget"},
  {"command": "gh -R nonsense pr merge 7 --squash", "merge": true, "repo": null},
  {"command": "gh --repo=a/b/c/d pr merge 7 --squash", "merge": true, "repo": null},
  {"command": "gh pr merge 7 --squash -R", "merge": true, "repo": null},
  {"command": "env GH_TOKEN=abc gh -R nonsense pr merge 7 --squash", "merge": true, "repo": null},
  {"command": "gh -R nonsense api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'", "merge": true, "repo": null},
  {"command": "gh -R acme/widget pr view 7 --json mergeable", "merge": false},
  {"command": "rtk gh --repo=acme/widget api repos/acme/widget/pulls/7/merge", "merge": false},
  {"command": "gh -R pr merge 7", "merge": false},
  {"command": "gh --squash pr merge 7", "merge": true, "gates": false, "why": "gh reads a flag it does not know in front of a subcommand as taking the next word, so it takes pr as the value of --squash, looks for a command named merge, has none, and runs nothing (measured on gh 2.89.0); the gates read it as gh does, and the mod refuses every flag in front of a subcommand that it does not know"},
  {"command": "gh pr --repo acme/widget merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr --repo=acme/widget merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr -Racme/widget merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr merge -R acme/widget 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr merge --repo acme/widget 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr merge --repo=acme/widget 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr merge 7 --squash -R acme/widget", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr merge 7 --squash --repo acme/widget", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr merge 7 --squash --repo=acme/widget", "merge": true, "repo": "acme/widget"},
  {"command": "gh -R acme/other pr -R acme/widget merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr -R acme/other merge 7 --squash -R acme/widget", "merge": true, "repo": "acme/widget"},
  {"command": "rtk gh pr -R acme/widget merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "env GH_TOKEN=abc gh pr --repo acme/widget merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "sudo env GH_TOKEN=abc rtk gh pr --repo=acme/widget merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr -R nonsense merge 7 --squash", "merge": true, "repo": null},
  {"command": "gh pr -R merge 7", "merge": false},
  {"command": "gh pr -R acme/widget view 7 --json mergeable", "merge": false},
  {"command": "GH_REPO=acme/widget gh pr merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "env GH_REPO=acme/widget gh pr merge 7 --squash", "merge": true, "repo": null, "gatesRepo": "acme/widget", "why": "gh merges in the repository GH_REPO names when the command names none (measured on gh 2.88.1), and the gates read it as that one, since they read which word stands before which; the mod's reader gives the settings a command runs with and the words it runs behind, never their order, so behind env or sudo it cannot tell a setting that reaches gh from one that word takes away, and refuses the merge as one whose repository cannot be told"},
  {"command": "env -u GH_HOST GH_REPO=acme/widget gh pr merge 7 --squash", "merge": true, "repo": null, "gatesRepo": "acme/widget", "why": "gh merges in the repository GH_REPO names when the command names none (measured on gh 2.88.1), and the gates read it as that one, since they read which word stands before which; the mod's reader gives the settings a command runs with and the words it runs behind, never their order, so behind env or sudo it cannot tell a setting that reaches gh from one that word takes away, and refuses the merge as one whose repository cannot be told"},
  {"command": "GH_REPO=acme/widget rtk gh pr merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "sudo env GH_REPO=acme/widget rtk gh pr merge 7 --squash", "merge": true, "repo": null, "gatesRepo": "acme/widget", "why": "gh merges in the repository GH_REPO names when the command names none (measured on gh 2.88.1), and the gates read it as that one, since they read which word stands before which; the mod's reader gives the settings a command runs with and the words it runs behind, never their order, so behind env or sudo it cannot tell a setting that reaches gh from one that word takes away, and refuses the merge as one whose repository cannot be told"},
  {"command": "GH_REPO=acme/other env GH_REPO=acme/widget gh pr merge 7 --squash", "merge": true, "repo": null, "gatesRepo": "acme/widget", "why": "gh merges in the repository GH_REPO names when the command names none (measured on gh 2.88.1), and the gates read it as that one, since they read which word stands before which; the mod's reader gives the settings a command runs with and the words it runs behind, never their order, so behind env or sudo it cannot tell a setting that reaches gh from one that word takes away, and refuses the merge as one whose repository cannot be told"},
  {"command": "GH_REPO=acme/other gh pr merge 7 --squash -R acme/widget", "merge": true, "repo": "acme/widget"},
  {"command": "GH_REPO=acme/other gh pr -R acme/widget merge 7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr merge https://github.com/acme/widget/pull/7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr merge https://github.com/acme/widget/pull/7 --squash -R acme/other", "merge": true, "repo": "acme/widget"},
  {"command": "gh -R acme/other pr merge https://github.com/acme/widget/pull/7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "gh pr -R acme/other merge https://github.com/acme/widget/pull/7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "GH_REPO=acme/other gh pr merge https://github.com/acme/widget/pull/7 --squash", "merge": true, "repo": "acme/widget"},
  {"command": "GH_REPO=nonsense gh pr merge 7 --squash", "merge": true, "repo": null},
  {"command": "GH_REPO=\"$R\" gh pr merge 7 --squash", "merge": true, "repo": null},
  {"command": "export GH_REPO=acme/widget && gh pr merge 7 --squash", "merge": true, "repo": "", "gatesRepo": null, "why": "gh merges in the repository an exported GH_REPO names; the gates refuse a merge naming no repository in a line that sets GH_REPO for the shell, and the mod's reader gives a command only the settings written in front of it, so the judge reads this merge as naming none, and the night's own guard refuses every GitHub write in a line that sets a GH_ variable (overnight.ts, hidden)"},
  {"command": "GH_REPO= gh pr merge 7 --squash", "merge": true, "repo": null, "why": "gh reads an empty GH_REPO as none and merges in the folder's (measured on gh 2.88.1); an empty value is what a variable never filled in leaves behind, so both refuse it rather than judge the folder's pull request"},
  {"command": "GH_REPO=acme/widget env -u GH_REPO gh pr merge 7 --squash", "merge": true, "repo": null},
  {"command": "GH_REPO=acme/widget sudo gh pr merge 7 --squash", "merge": true, "repo": null},
  {"command": "GH_REPO=acme/widget gh pr view 7 --json mergeable", "merge": false},
  {"command": "GH_REPO=acme/widget gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'", "merge": true, "repo": "acme/widget"},
  {"command": "env GH_REPO=acme/widget gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'", "merge": true, "repo": null, "gatesRepo": "acme/widget", "why": "gh merges in the repository GH_REPO names when the command names none (measured on gh 2.88.1), and the gates read it as that one, since they read which word stands before which; the mod's reader gives the settings a command runs with and the words it runs behind, never their order, so behind env or sudo it cannot tell a setting that reaches gh from one that word takes away, and refuses the merge as one whose repository cannot be told"},
  {"command": "GH_REPO=acme/widget rtk gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'", "merge": true, "repo": "acme/widget"},
  {"command": "GH_REPO=acme/widget gh api -X PUT repos/:owner/:repo/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "GH_REPO=acme/other gh api -X PUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "GH_REPO=nonsense gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'", "merge": true, "repo": null},
  {"command": "GH_REPO=acme/widget gh api 'repos/{owner}/{repo}/pulls/7/merge'", "merge": false},
  {"command": "gh api -R acme/widget -X PUT 'repos/{owner}/{repo}/pulls/7/merge'", "merge": false, "gates": true, "gatesRepo": null, "why": "gh api takes no repository flag and refuses the call (measured on gh 2.88.1: unknown flag), so nothing merges however this is read; the gates refuse a call through gh api that would merge and carries one after api, as a repository that cannot be told, and the mod reads -R there as taking no value and the word after it as the endpoint, which is no merge"},
  {"command": "gh api --repo acme/widget -X PUT 'repos/{owner}/{repo}/pulls/7/merge'", "merge": true, "repo": "acme/widget", "gatesRepo": null, "why": "gh api takes no repository flag and refuses the call (measured on gh 2.88.1: unknown flag), so nothing merges however this is read; the gates refuse a call through gh api that would merge and carries one after api, as a repository that cannot be told, and the mod reads the flag as naming the repository"},
  {"command": "gh api --repo=acme/widget -X PUT 'repos/{owner}/{repo}/pulls/7/merge'", "merge": true, "repo": "acme/widget", "gatesRepo": null, "why": "gh api takes no repository flag and refuses the call (measured on gh 2.88.1: unknown flag), so nothing merges however this is read; the gates refuse a call through gh api that would merge and carries one after api, as a repository that cannot be told, and the mod reads the flag as naming the repository"},
  {"command": "gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge' -R acme/widget", "merge": true, "repo": null, "why": "gh api takes no repository flag and refuses the call (measured on gh 2.88.1: unknown flag), so nothing merges however this is read; the gates refuse a call through gh api that would merge and carries one after api, as a repository that cannot be told, and so does the mod, which reads -R after the endpoint as a word it cannot place"},
  {"command": "gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge' --repo acme/widget", "merge": true, "repo": "acme/widget", "gatesRepo": null, "why": "gh api takes no repository flag and refuses the call (measured on gh 2.88.1: unknown flag), so nothing merges however this is read; the gates refuse a call through gh api that would merge and carries one after api, as a repository that cannot be told, and the mod reads the flag as naming the repository"},
  {"command": "gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge' --repo=acme/widget", "merge": true, "repo": "acme/widget", "gatesRepo": null, "why": "gh api takes no repository flag and refuses the call (measured on gh 2.88.1: unknown flag), so nothing merges however this is read; the gates refuse a call through gh api that would merge and carries one after api, as a repository that cannot be told, and the mod reads the flag as naming the repository"},
  {"command": "GH_REPO=acme/widget gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which GH_REPO does not move (measured on gh 2.88.1: the request goes to the graphql address all the same), so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the merge by the repository the command names, else by the folder's, whatever GH_REPO says"},
  {"command": "env GH_REPO=acme/widget gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which GH_REPO does not move (measured on gh 2.88.1: the request goes to the graphql address all the same), so this row can name none: the gates ask GitHub which pull request the node is, and the mod judges the merge by the repository the command names, else by the folder's, whatever GH_REPO says"},
  {"command": "gh api -R acme/widget graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": false, "gates": true, "why": "gh api takes no repository flag and refuses the call (measured on gh 2.88.1: unknown flag), so nothing merges however this is read, and a GraphQL merge names its pull request by a node id, so this row can name no repository: the gates refuse a call through gh api that would merge and carries the flag after api, and the mod reads the flag as mod-kit's reader of gh does"},
  {"command": "gh api graphql -R acme/widget -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "gh api takes no repository flag and refuses the call (measured on gh 2.88.1: unknown flag), so nothing merges however this is read, and a GraphQL merge names its pull request by a node id, so this row can name no repository: the gates refuse a call through gh api that would merge and carries the flag after api, and the mod reads the flag as mod-kit's reader of gh does"},
  {"command": "NOTE+=x gh pr merge 7 --squash", "merge": true, "repo": ""},
  {"command": "NOTE+=x rtk gh pr merge 7 --squash", "merge": true, "repo": ""},
  {"command": "NOTE+=x env gh pr merge 7 --squash", "merge": true, "repo": ""},
  {"command": "NOTE=a NOTE+=b gh pr merge 7 --squash -R acme/widget", "merge": true, "repo": "acme/widget"},
  {"command": "NOTE+=x gh api -X PUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": "acme/widget"},
  {"command": "NOTE+=x gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "why": "a GraphQL merge names its pull request by a node id, which no setting in front of the command moves, so the row holds both to reading the merge and names no repository"},
  {"command": "NOTE+=x gh pr view 7 --json mergeable", "merge": false},
  {"command": "GH_REPO+=acme/widget gh pr merge 7 --squash", "merge": true, "repo": null, "why": "GH_REPO+= adds to whatever GH_REPO already holds in the session, which nothing in the command shows, so the repository gh merges in cannot be told and both refuse it"},
  {"command": "GH_REPO+=acme/widget rtk gh pr merge 7 --squash", "merge": true, "repo": null, "why": "GH_REPO+= adds to whatever GH_REPO already holds in the session, which nothing in the command shows, so the repository gh merges in cannot be told and both refuse it"},
  {"command": "GH_REPO+=acme/widget gh api -X PUT 'repos/{owner}/{repo}/pulls/7/merge'", "merge": true, "repo": null, "why": "GH_REPO+= adds to whatever GH_REPO already holds in the session, which nothing in the command shows, so the repository gh merges in cannot be told and both refuse it"},
  {"command": "GH_REPO+=acme/other gh pr merge 7 --squash -R acme/widget", "merge": true, "repo": "acme/widget"},
  {"command": "GH_HOST+=x gh pr merge 7 --squash", "merge": true, "repo": null, "why": "GH_HOST+= adds to whatever GH_HOST already holds in the session, which nothing in the command shows, so the host gh sends the merge to cannot be told and both refuse it"},
  {"command": "GH_HOST+=x gh pr merge 7 --squash -R acme/widget", "merge": true, "repo": null, "why": "GH_HOST+= adds to whatever GH_HOST already holds in the session, which nothing in the command shows, so the host gh sends the merge to cannot be told and both refuse it"},
  {"command": "GH_HOST+=x rtk gh pr merge 7 --squash", "merge": true, "repo": null, "why": "GH_HOST+= adds to whatever GH_HOST already holds in the session, which nothing in the command shows, so the host gh sends the merge to cannot be told and both refuse it"},
  {"command": "GH_HOST+=x gh api -X PUT repos/acme/widget/pulls/7/merge", "merge": true, "repo": null, "why": "GH_HOST+= adds to whatever GH_HOST already holds in the session, which nothing in the command shows, so the host gh sends the merge to cannot be told and both refuse it"},
  {"command": "GH_HOST+=x gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }'", "merge": true, "repo": null, "why": "GH_HOST+= adds to whatever GH_HOST already holds in the session, which nothing in the command shows, so the host gh sends the merge to cannot be told and both refuse it"},
  {"command": "GH_HOST+=x gh pr view 7 --json mergeable", "merge": false},
  {"command": "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_kwDOA1\"}) { clientMutationId } }' --repo acme/widget","merge": true, "why": "gh api takes no repository flag and refuses the call (measured on gh 2.88.1: unknown flag), so nothing merges however this is read, and a GraphQL merge names its pull request by a node id, so this row can name no repository: the gates refuse a call through gh api that would merge and carries the flag after api, and the mod reads the flag as mod-kit's reader of gh does"},
]
