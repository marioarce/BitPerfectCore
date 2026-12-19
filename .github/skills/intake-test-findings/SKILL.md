---
name: intake-test-findings
description: Turn the owner's device test results or TestFlight feedback for the Perfecta ecosystem into the right GitHub record. A pass becomes a results comment, a failure caused by the change becomes a reopen on the pull request, and anything else becomes a new issue. Use whenever the owner reports what they saw on a real device.
---
<!-- Synced from Perfecta-docs (ai/agents-tooling/github). Edit it there, then run ai/agents-tooling/scripts/sync.sh. -->

# Intake test findings

## 1. Collect

From the owner's message and the evidence it names (logs, screenshots, Activity Monitor values, test folders such as `MacBook-2012-tests/10`):

- the build tested: branch and commit, or the TestFlight version and build;
- the device, the OS and the audio setup;
- each case run: its ID from the test plan when there is one, the steps, the expected result and the actual result;
- the measurements, with units.

Ask the owner for whatever is missing before you sort anything. Do not fill gaps with guesses.

## 2. Sort each result

| The result is… | It becomes… |
|---|---|
| A pass | A line in the results comment on the issue |
| A failure caused by the change, or an acceptance criterion not met | A reopen on the pull request that caused it |
| A problem that was already there (check it on the base branch or an earlier build), or outside the issue's scope | A new issue, linked from the current one |
| TestFlight feedback that is not about an open issue | A new issue |
| Unclear | A question to the owner |

## 3. Write it up

**Results** on the issue:

```markdown
## Device test results: MacBook Pro 2012, macOS 10.15.8

Build: `fix/remote-connection-leak` at `abc1234` (`scripts/build-2012.sh`). Evidence: `MacBook-2012-tests/10`.

| Case | Result | Notes |
|---|---|---|
| C4 | ✅ | Energy Impact under 6 with the channel levels on |
| DT20-3 | ❌ | See the reopen on #34 |
```

**Reopen** on the pull request. First count the earlier `## Reopen:` comments for the issue. If there are already two, do not post a third: set `status:blocked` and hand off to the PM / Lead with the results.

```markdown
## Reopen: <what failed>

Case <ID> on <device>, build `<commit>`.

**Steps:** 1. … 2. …
**Expected:** …
**Actual:** …
**Evidence:** `<folder>/<file>`
```

```bash
gh pr comment <pr> -R marioarce/<repo> --body-file "$TMPDIR/reopen.md"
gh issue view <n> -R marioarce/<repo> --json labels -q '.labels[].name'   # the current status label
gh issue edit <n> -R marioarce/<repo> --add-label reopened,status:changes-requested --remove-label <current status label>
```

For a perfecta-ai pull request, the reopen on the pull request is public: only the heading and the case in public words. The steps, devices, builds and evidence go in a comment on the issue ([REPOSITORIES.md](../../REPOSITORIES.md#public-repo-perfecta-ai)).

**New issue**: use the skill `triage-issue`, with "Found while testing #<n>" in the additional context. Comment on the current issue with the link.

## 4. Keep the test plans current

When a case was run that is not in Perfecta-docs `testing/HARDWARE_TEST_PLAN.md` or `testing/DESK_TEST_PLAN.md`, add it with the next free ID in the right section, on the issue's branch in Perfecta-docs: `docs(testing): add <case>`.

## 5. Hand off

- Reopen: to the developer (skill `address-review`).
- All passed: to the PM / Lead, for the merge order once the review is approved. When commits were added after the build you tested, say whether the tests must run again, and why.
