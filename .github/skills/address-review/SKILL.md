---
name: address-review
description: Address peer review findings or a QA reopen on the pull requests of an issue in the Perfecta ecosystem. Collects every comment, fixes them in new commits, replies to each comment with the commit or the reason, posts the round summary, and asks for the next review. Use after a CHANGES REQUESTED verdict, a reopen, or new review comments.
---
<!-- Synced from Perfecta-docs (ai/agents-tooling/github). Edit it there, then run ai/agents-tooling/scripts/sync.sh. -->

# Address the review

## 1. Collect every comment

For every pull request of the issue:

```bash
gh pr view <pr> -R marioarce/<repo> --comments                          # summaries, verdicts, reopens
gh api repos/marioarce/<repo>/pulls/<pr>/comments --paginate \
  -q '.[] | {id, path, line, user: .user.login, in_reply_to_id, body}'  # inline comments
gh issue view <n> -R marioarce/<repo> --comments                        # issue comments, device test results
```

Make a list: comment ID, pull request, severity, what is asked, and your decision (fix, or not with a reason). The open findings are the threads that are not resolved (the `reviewThreads` query in the skill `peer-review` shows `isResolved`), and the reviewer's newest comment in each.

## 2. Fix

- Work on the same branches. Pull first: `git pull --ff-only`.
- Fix every finding, including low findings and nits, unless there is a reason not to. A reason is a fact (a spec, a measurement, a constraint), not a preference.
- A finding that changes the plan or the acceptance criteria goes to the architect on the issue first.
- Build and run the tests again in every repo touched.
- Commit with the skill `commit-changes`: new commits, never amend or force-push. One commit per finding or per group of findings with the same purpose.
- Update the docs, the changelog and the description file in Perfecta-docs when the fixes change what they say.

## 3. Reply to every comment

Replies go to the first comment of the thread: use the comment's `in_reply_to_id` when it has one, and its `id` otherwise.

```bash
gh api repos/marioarce/<repo>/pulls/<pr>/comments/<first comment id>/replies -f body="Done in abc1234. <What changed, in one line.>"
```

- `Done in abc1234.` and one line on what changed.
- `Not changed:` and the reason.
- `Question:` and the question, when the finding is unclear.

Reply to summary comments and reopens with an issue comment on the pull request that answers each point.

In perfecta-ai, every reply is public: `Done in abc1234.` and one line in public words. Anything that needs private detail goes in the summary on the issue ([REPOSITORIES.md](../../REPOSITORIES.md#public-repo-perfecta-ai)).

## 4. Summarize

Post `## Review addressed, round <n>` on each pull request and on the issue (for perfecta-ai, on the issue only):

```markdown
## Review addressed, round 1

All findings were fixed, except one explained below.

PerfectaRemoteKit, marioarce/PerfectaRemoteKit#2:
- The final receive context also ends a connection (`d4a5361`).
- …

Perfecta, #34:
- …
- Not changed: <finding>, because <reason>.

**Tests:** `swift test` 57/57 ✅ · `xcodebuild test` 123/123 ✅, no new warnings.
```

Update each pull request description when the changes make it wrong, and the description file in Perfecta-docs to match.

## 5. Ask for the next round

First check the count: if round 3 already ended without approval, do not ask for a fourth. Set `status:blocked` and hand off to the PM / Lead.

```bash
gh issue edit <n> -R marioarce/<repo> --add-label status:in-review --remove-label status:changes-requested
gh pr edit <pr> -R marioarce/<repo> --add-reviewer mario-wic
```

Tell the owner the next review round can start, in a new session with the `peer-reviewer` agent. For a reopen, also say which device test cases to run again.
