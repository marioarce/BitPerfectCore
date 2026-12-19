---
name: peer-review
description: Peer review every pull request of an issue in the Perfecta ecosystem. Checks out and builds the branches, runs the tests, reviews against the issue, plan, docs, standards and codebase, posts inline findings with severities and a structured verdict under the mario-wic account. Use for every review round; never changes code and never merges.
---
<!-- Synced from Perfecta-docs (ai/agents-tooling/github). Edit it there, then run ai/agents-tooling/scripts/sync.sh. -->

# Peer review

## 0. Account

Every GitHub write in a review uses the reviewer account, for that command only:

```bash
export REVIEWER_TOKEN="$(gh auth token --user mario-wic)"
GH_TOKEN="$REVIEWER_TOKEN" gh api user -q .login   # must print mario-wic
```

Prefix every write with `GH_TOKEN="$REVIEWER_TOKEN"`. Never run `gh auth switch`. If `mario-wic` has no access to a repo, stop and tell the owner ([REPOSITORIES.md](../../REPOSITORIES.md#setup)).

## 1. Gather

```bash
gh issue view <n> -R marioarce/<repo> --comments
gh pr view <pr> -R marioarce/<repo> --json title,body,headRefName,baseRefName,headRefOid,commits,files
gh pr diff <pr> -R marioarce/<repo>
gh api repos/marioarce/<repo>/pulls/<pr>/comments --paginate   # earlier inline comments and replies
gh pr view <pr> -R marioarce/<repo> --comments                  # earlier summaries
```

Find the round number: 1 plus the number of earlier `## Peer review, round` summaries. If round 3 already ended without approval, do not start a fourth: hand off to the PM / Lead.

The open threads, with their IDs and whether they are resolved:

```bash
gh api graphql -F owner=marioarce -F name=<repo> -F number=<pr> -f query='
query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) {
    pullRequest(number: $number) {
      reviewThreads(first: 100) {
        nodes { id isResolved comments(first: 50) { nodes { databaseId author { login } path line body } } }
      }
    }
  }
}'
```

## 2. Build and test, in your own worktrees

Other sessions (the developer, the owner) use the clones in the parent folder. Never switch branches, reset or build there. Build in a review folder that keeps the sibling layout the Xcode projects need (`../../BitPerfectCore` from Perfecta):

```bash
review="<parent>/.review/<repo>-<issue>"   # for example …/.review/Perfecta-33
mkdir -p "$review"
# For every repo with a pull request: its head commit
git -C <parent>/<repo> fetch origin
git -C <parent>/<repo> worktree add --detach "$review/<repo>" origin/<branch>
# For every package an app builds from, with no pull request: its base branch
git -C <parent>/<package> worktree add --detach "$review/<package>" origin/development
```

In a later round, fetch and move each worktree to the new head: `git -C "$review/<repo>" checkout --detach origin/<branch>` after `git -C <parent>/<repo> fetch origin`.

Run the build and test commands from [REPOSITORIES.md](../../REPOSITORIES.md#build-and-test) inside `$review/<repo>`. Write down the commands, the counts and any new warnings.

For a bug fix, check that the new test fails on the old code when you can, in the worktree:

```bash
git -C "$review/<repo>" checkout --detach origin/<base>
git -C "$review/<repo>" checkout origin/<branch> -- <test file>
<test command, filtered to the new test>
git -C "$review/<repo>" reset --hard && git -C "$review/<repo>" checkout --detach origin/<branch>
```

When something cannot run here (a password prompt, a real device), say so and leave it to the device tests. Do not count it as passed.

**Docs-only pull requests** (Perfecta-docs, BitPerfectCore-docs, perfecta-ai) have no build. Check every link and every statement about the code against the code itself, and write `Build: N/A (docs)` in the verdict.

**perfecta-ai** becomes public, so its pull requests also get the public check ([REPOSITORIES.md](../../REPOSITORIES.md#public-repo-perfecta-ai)):

- Run `ai/agents-tooling/scripts/sync.sh --check perfecta-ai` from the Perfecta-docs worktree, with `PERFECTA_PARENT_DIRECTORY="$review"`. It needs GitHub.
- Open every binary file the pull request adds or changes (images, PDFs, archives), and check what it shows and its metadata (EXIF and other image data, PDF properties, the names inside an archive). Each one must have its blob ID in `ai/agents-tooling/scripts/public-binaries.txt` on the Perfecta-docs branch, added by the developer after the same check. The public check fails on any binary that is not listed.
- Read the pull request title, the body and every comment against the same rule.
- Write the inline comments and the verdict on the pull request in public words. A finding that needs private detail (a Perfecta file and line, a machine, a device test) is written in full in the summary on the issue. The inline comment says what to change in public words, and names the finding by its ID.
- Add `**Public check:** passed` or `**Public check:** failed (<what>)` to the verdict block.

When the review is done (approved or not), remove the worktrees: `git -C <parent>/<repo> worktree remove "$review/<repo>"` for each, then delete `$review`.

## 3. Review

Go through each pull request with these questions:

| Area | Questions |
|---|---|
| Solution | Does it fix the root cause, or meet every acceptance criterion? Does it match the plan, any plan update, and the UX decisions? Is anything missing? |
| Correctness | Edge cases, errors, threading, the main and audio threads, resource lifetime, compatibility with macOS 10.15 / iOS 17, the Remote protocol both ways |
| Standards | The review checklist in [CODING_STANDARDS.md](../../CODING_STANDARDS.md#review-checklist) |
| Consistency | With the codebase, the specs in Perfecta-docs, the business rules and the UI terms. Every contradiction is a finding |
| Tests | Do they prove the behavior? Deterministic? Would they catch a regression? |
| Docs and history | Changelog, Perfecta-docs, the description file, the commits ([COMMIT_GUIDELINES.md](../../COMMIT_GUIDELINES.md)), no tool references |

In round 2 and later, check every earlier finding and its reply first.

## 4. Inline findings

One comment per finding, on the line it is about, starting with its severity ([CONSISTENCY_GUIDELINES.md](../../CONSISTENCY_GUIDELINES.md#review-severity)): what is wrong, why it matters, how to fix it.

Post them as one review. Write a JSON file:

```json
{
  "commit_id": "<headRefOid>",
  "event": "COMMENT",
  "body": "",
  "comments": [
    { "path": "Perfecta/Perfecta/RemoteServer.swift", "line": 142, "side": "RIGHT",
      "body": "Low: `writeConnections()` runs before `group.notify`, so …" }
  ]
}
```

```bash
GH_TOKEN="$REVIEWER_TOKEN" gh api repos/marioarce/<repo>/pulls/<pr>/reviews --input "$TMPDIR/review.json"
```

Resolve your earlier threads that are fixed (the thread `id` comes from the query in step 1), and reply on the ones that are not:

```bash
GH_TOKEN="$REVIEWER_TOKEN" gh api graphql -f threadId=<thread id> -f query='
mutation($threadId: ID!) { resolveReviewThread(input: {threadId: $threadId}) { thread { isResolved } } }'
```

## 5. Verdict

Post a review with the summary and the verdict block from [WORKFLOW.md](../../WORKFLOW.md#verdict):

```markdown
## Peer review, round 1

Reviewed: <pull requests and commits>. <One or two sentences: the overall result.>

| Root cause or criterion | Fixed by | Review |
|---|---|---|
| RC1: … | … | ✅ Confirmed: … |

Findings that need action:
- **High**: … (`RemoteServer.swift:142`)

<verdict block>
```

```bash
GH_TOKEN="$REVIEWER_TOKEN" gh pr review <pr> -R marioarce/<repo> --request-changes --body-file "$TMPDIR/verdict.md"
# or --approve when APPROVED, or --comment when BLOCKED
```

Post a short version on the issue (verdict, findings count, merge order, what is waited for) with `GH_TOKEN="$REVIEWER_TOKEN" gh issue comment`. Then move the status, with the default account (labels are not review comments): `status:changes-requested` when changes are requested, `status:blocked` when blocked. When approved, keep `status:in-review` and say in the summary that it waits for the device tests.

## Rules

- Never edit, commit, push or merge. Never touch the clones other sessions use: work only in your worktrees.
- Approve only after you have built and run the tests yourself (or checked the facts, for docs), with no blockers and no high findings left.
- Round 3 without approval: say so in the verdict and hand off to the PM / Lead.
