---
name: open-pull-request
description: Open the pull requests for an issue in the Perfecta ecosystem, one per repo, with the shared template, the cross links, the description file in Perfecta-docs, and the summary comment on the issue. Use when the implementation is committed, built and tested.
---
<!-- Synced from Perfecta-docs (ai/agents-tooling/github). Edit it there, then run ai/agents-tooling/scripts/sync.sh. -->

# Open the pull requests

## 1. Before opening

- Every item of "Done" in [WORKFLOW.md](../../WORKFLOW.md#definitions) is true.
- Every branch is pushed: `git status -sb` shows no commits ahead of the remote.
- You know the build and test commands you ran and their results.
- You know the merge order ([REPOSITORIES.md](../../REPOSITORIES.md#merge-order)).

## 2. Write the description

Fill in `.github/pull_request_template.md`, with every section and nothing left as a placeholder. Use the house style:

- `## <Short title>`, then `Refs #<n>` (same repo) or `Refs marioarce/<repo>#<n>` (other repo). Never `Fixes`: in a repo whose pull requests go to the default branch, it would close the issue on merge, and the PM / Lead closes every issue with `## Done` ([REPOSITORIES.md](../../REPOSITORIES.md#repos)).
- `Goes with:` the other pull requests of the issue. Fill this in once all are open.
- A short paragraph on what the user saw and the cause, linking the analysis on the issue.
- `### Changes`: bullets that start with the **area** and the `File` or `Type`, and say what changes for the user or the caller. Name the constants and their values.
- `### Tests`: the commands and results, the new tests (for a bug: "fails on the old code with …"), and what is left to the device tests.

For perfecta-ai, the title, the body and the description file are public: write them in public words, and keep the test commands and device details for the summary on the issue ([REPOSITORIES.md](../../REPOSITORIES.md#public-repo-perfecta-ai)).

Save the same text as the description file in Perfecta-docs: `pull-requests/<prefix>-<topic>.md` (prefixes are in [REPOSITORIES.md](../../REPOSITORIES.md#where-things-live)). Commit it on the issue's branch in Perfecta-docs: `docs(pull-requests): add the <topic> description`.

## 3. Open them

In merge order, packages first:

```bash
gh api user -q .login   # must be marioarce
gh pr create -R marioarce/<repo> \
  --base <base> \
  --head <branch> \
  --title "<type>(<scope>): <subject>" \
  --body-file "$TMPDIR/pr-body.md"
```

- The base is the **Pull requests go to** branch in [REPOSITORIES.md](../../REPOSITORIES.md#repos): `development`, or `main` in Perfecta-docs and BitPerfectCore-docs.
- The title follows [CONSISTENCY_GUIDELINES.md](../../CONSISTENCY_GUIDELINES.md#pull-requests): `<type>(<scope>): <what changes in this repo>`, or `docs: <topic> (<what is inside>)` for a docs repo. Check the recent titles first: `gh pr list -R marioarce/<repo> --state closed --limit 10`.
- When every pull request is open, update each `Goes with:` line with the full references: `gh pr edit <n> -R marioarce/<repo> --body-file …`. Update the Perfecta-docs description files to match.

## 4. Summarize

Post `## Fix ready for review` (or `## Feature ready for review`) on the issue:

```markdown
## Fix ready for review

Following the analysis above.

### PerfectaRemoteKit, marioarce/PerfectaRemoteKit#2 (`fix/remote-connection-leak`)
- **Root cause fixed**: …
- New test: … **On the old code it fails** with …

### Perfecta, #34 (`fix/remote-connection-leak`)
- …

**Tests:** `swift test` 55/55 ✅ · `xcodebuild test` 119/119 ✅, no new warnings.
**Device tests:** <cases> on <devices>.
**Merge order:** 1. marioarce/PerfectaRemoteKit#2 → 2. #34 → 3. marioarce/Perfecta-docs#1
```

```bash
gh issue comment <n> -R marioarce/<repo> --body-file "$TMPDIR/summary.md"
gh issue edit <n> -R marioarce/<repo> --add-label status:in-review --remove-label status:in-progress
```

Never merge, and never approve your own pull request. Tell the owner the pull requests are ready for the device tests, and for the peer review in a new session with the `peer-reviewer` agent.
