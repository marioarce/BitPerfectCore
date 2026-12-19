<!-- Synced from Perfecta-docs (ai/agents-tooling/github). Edit it there, then run ai/agents-tooling/scripts/sync.sh. -->

# Workflow

How work moves from a request to a merged pull request in the Perfecta ecosystem.

People and agents follow the same workflow. They use the same issue forms, pull request template, labels and writing style. A reader of an issue or a pull request should see what was decided and why, without needing to know who wrote each comment.

Related rules: [COMMIT_GUIDELINES.md](COMMIT_GUIDELINES.md), [CODING_STANDARDS.md](CODING_STANDARDS.md), [CONSISTENCY_GUIDELINES.md](CONSISTENCY_GUIDELINES.md), [REPOSITORIES.md](REPOSITORIES.md).

## Principles

1. **GitHub is the record, not the chat.** The issue says what and why. The analysis comment and Perfecta-docs say how. The pull request shows the change. The comments hold the decisions. Every session starts by reading them and ends by writing back to them.
2. **One role at a time.** Each role does its own job and hands off. The developer never approves their own work. The reviewer never changes the code.
3. **A fresh session for each role.** Development and peer review run in separate sessions. Each session reads the issue, the pull requests, their comments and the docs, instead of relying on memory. Handoffs inside one chat keep that chat's context, so a peer review always starts as a new session.
4. **Evidence over opinion.** Every finding says if it is *confirmed* (seen in the logs, the code or a test) or *inferred* (likely, but still needs a measurement). Every review states the commands it ran and their results.
5. **People decide.** The owner approves the plan, tests on real devices, and is the only one who merges.
6. **Small and complete.** One issue has one purpose. Commits and pull requests are small, and nothing is left half done.

## Roles

All roles act as senior, experienced professionals. The middle developer takes only small, well-defined tasks.

| Role | Agent | Does | Never |
|---|---|---|---|
| Owner (person) | | Raises requests, approves plans, tests on real devices and through TestFlight, merges in the given order | |
| PM / Lead | `pm-lead` | Triage, creates the issue, picks the team, moves the status, keeps the loop limits, gives the merge order | Writes code, approves a plan, merges |
| Senior Software Architect | `architect` | Root cause, options, design, plan with acceptance criteria, risks, repos and merge order | Changes production code |
| Senior UX/UI Specialist | `ux-ui-specialist` | Works with the architect when a task touches the interface: user flows, layout, states, accessibility, macOS and iOS conventions | Changes production code |
| Senior Developer | `senior-dev` | Branches, code, tests, docs, commits, pull requests, answers to the review | Approves own work, changes the acceptance criteria, merges |
| Middle Developer | `middle-dev` | The same as the Senior Developer, for tasks labelled `effort:small`. Has UI/UX experience for interface work | Makes design decisions (they go back to the architect), merges |
| Senior Peer Reviewer | `peer-reviewer` | Builds, runs the tests, reviews against the issue, the plan, the docs and the standards, gives the verdict | Changes code, merges |
| Senior QA Engineer | `qa` | Turns the acceptance criteria into device test steps, turns the owner's test results into reopen comments or new issues | Changes code, merges |

When a task touches the interface (label `needs:ux`):
- the architect and the UX/UI specialist do the analysis and the design together;
- the developer must have UI/UX experience (both developer agents do);
- the reviewer also checks the result against the UX decisions.

## Stages

```
Intake → Triage → Analysis → Plan approved → Implementation → Peer review ⇄ Fixes
       → Device tests ⇄ Reopen → Ready to merge → Merged (by the owner) → Closed
```

| # | Stage | Who | Output | Status label |
|---|---|---|---|---|
| 0 | Intake | Owner | A request, a device test result, TestFlight feedback or a review finding | |
| 1 | Triage | PM / Lead | Issue from the bug, feature or task form, with acceptance criteria, labels and the team | `status:triage` |
| 2 | Analysis | Architect (+ UX/UI) | Analysis comment on the issue. Design in Perfecta-docs when needed | `status:analysis` |
| 3 | Plan approval | Owner | "Go" on the issue, or questions | `status:ready` |
| 4 | Implementation | Senior or Middle Developer | Branches, commits, pull requests, a summary comment on the issue | `status:in-progress` |
| 5 | Peer review | Peer Reviewer | Inline comments and a verdict on every pull request | `status:in-review` |
| 6 | Fixes | Developer | A reply to every review comment, and a summary comment | `status:changes-requested` |
| 7 | Device tests | Owner, helped by QA | Test results. A reopen or a new issue when something fails | `status:device-testing` |
| 8 | Ready to merge | PM / Lead | The merge order, as a comment on the issue | `status:ready-to-merge` |
| 9 | Merged and closed | Owner, then PM / Lead | Pull requests merged, closing comment, issue closed | |

An issue has one status label at a time. The role that finishes a stage moves the label: it removes the current `status:` label (`gh issue view <n> --json labels`) and adds the new one in the same command. `status:blocked` can replace any status. It needs a comment that says what blocks the work and who has to act.

When several pull requests or results disagree, the issue shows the least advanced: any pull request with changes requested, or any failed device test, means `status:changes-requested` for the issue.

Device tests (stage 7) can start as soon as the pull requests exist, in parallel with the review. Stage 8 needs both: the review approved and the device tests passed.

### 1. Triage (PM / Lead)

- Search open and closed issues first. Add to an existing issue rather than open a duplicate.
- Open the issue in the repo where the user sees the problem. When a change touches several repos, the issue lives in the main repo affected and lists the others.
- Fill every section of the form. Write acceptance criteria that someone can check.
- Add the labels: type, `area:` when the repo has them, and `needs:ux`, `effort:small` or `risk:high` when they apply.
- Pick the team: `effort:small` goes to the middle developer, everything else to the senior developer.
- Name the evidence (logs, screenshots, test folders). When the owner attaches files by hand, say so in the issue.

### 2. Analysis (Architect, with the UX/UI Specialist for `needs:ux`)

No code changes in this stage. The analysis is one comment on the issue:

1. **Scope**: "Analysis only: no code was changed", the build and branches analysed, and the evidence read.
2. **TL;DR**: the cause or the decision in three to five bullets.
3. **Findings**: numbered root causes (RC1, RC2…), each marked *confirmed* or *inferred*, with file and line references.
4. **Options**, when there is a real choice: pros, cons, cost and a recommendation. Options are discussed with the owner before the plan is final.
5. **Plan**: for each repo, the branch name, the changes, the tests to add and the docs to update.
6. **Acceptance criteria**, refined from the issue.
7. **Risks** and the **device tests** needed, named from `testing/HARDWARE_TEST_PLAN.md` or `testing/DESK_TEST_PLAN.md` in Perfecta-docs.
8. **Merge order**, when more than one pull request is planned.
9. **Open questions** for the owner.

Design that outlives the issue (a spec, a protocol, a new mechanism) goes into Perfecta-docs, in the folder for its area, on the issue's branch name. The architect commits and pushes it, and the comment links to it.

### 3. Plan approval (Owner)

The owner answers on the issue or in the session: go, change, or stop. Nothing is implemented before "go". When the owner says "go" in a session, the agent of that session records it on the issue (`Plan approved by the owner, <date>.`, with any change the owner asked for) and sets `status:ready`.

### 4. Implementation (Developer)

- Pull the base branch, then create the same branch name in every repo the plan touches ([COMMIT_GUIDELINES.md](COMMIT_GUIDELINES.md#branches)). Where the branch already exists (the architect's docs in Perfecta-docs), check it out and pull it instead.
- Follow the plan. When the plan turns out wrong, stop and comment on the issue. The architect posts a `## Plan update`. A change to the scope, the acceptance criteria, the repos or the behavior the user sees needs the owner's approval. A technical correction that reaches the same result (another file, another type) does not.
- Build and run the tests in every repo touched ([REPOSITORIES.md](REPOSITORIES.md)). Add tests for the new behavior. For a bug, add a test that fails on the old code.
- Update the docs and the changelog in the same set of pull requests.
- Commit file by file, or by group of files with the same purpose (skill `commit-changes`).
- Open one pull request per repo (skill `open-pull-request`), with a summary comment on the issue.

### 5. Peer review (Peer Reviewer)

The review runs in a separate session, under the reviewer's GitHub account ([Accounts](#accounts)), with the skill `peer-review`. The reviewer:

- checks out every branch in its own worktrees, never in the clones other sessions use, then builds and runs the tests (docs-only pull requests have no build: the reviewer checks the links and the facts against the code instead);
- reviews the changes against the issue, the analysis, the acceptance criteria, the docs in Perfecta-docs, the standards and the rest of the codebase;
- leaves inline comments, each with a severity ([CONSISTENCY_GUIDELINES.md](CONSISTENCY_GUIDELINES.md#review-severity));
- posts the verdict on each pull request and a short summary on the issue.

#### Verdict

The last block of every review summary, so the next role can read it at a glance:

```
**Verdict:** APPROVED | CHANGES REQUESTED | BLOCKED
**Round:** 1 of 3
**Findings:** 0 blockers · 0 high · 2 low · 3 nits · 1 question
**Build:** `swift build` ✅ · **Tests:** `swift test` 55/55 ✅
**Reviewed:** marioarce/PerfectaRemoteKit#2 at `c9a23f4`, marioarce/Perfecta#34 at `75514b1`
**Waiting for:** device tests (owner) | fixes (developer) | nothing
**Merge order:** 1. marioarce/PerfectaRemoteKit#2 → 2. marioarce/Perfecta#34 → 3. marioarce/Perfecta-docs#1
```

- **APPROVED**: no blockers and no high findings are left. Low findings and nits may stay open when the reply explains why.
- **CHANGES REQUESTED**: at least one blocker or high finding.
- **BLOCKED**: the review cannot finish (the build fails, a pull request is missing, the plan contradicts the docs). The PM / Lead takes it to the owner.

### 6. Fixes (Developer)

- Address every comment, including low findings and nits, unless there is a reason not to (skill `address-review`).
- Make new commits. Do not amend or force-push a branch under review.
- Reply to every comment: `Done in abc1234.` with a line on what changed, `Not changed:` with the reason, or a question back.
- Add one summary comment, in bullets, on each pull request and on the issue. Then ask for the next review round.

### 7. Device tests (Owner, helped by QA)

Unit tests cannot cover real hardware: the DAC, the 2012 Mac, the iPhone on the local network, TestFlight builds. The owner tests on the real devices during development, during review, and as QA before the merge.

- QA lists the test steps before the owner tests: the acceptance criteria and the cases named in the plan.
- The owner shares the results in the session or on the issue: what was done, what was seen, and where the logs and screenshots are.
- QA writes the results up (skill `intake-test-findings`):
  - a failure caused by the change, or an acceptance criterion not met: a **reopen** comment on the pull request (label `reopened`, status `status:changes-requested`), back to the developer;
  - a problem that was already there, or that is out of scope: a **new issue**, linked from the current one;
  - a pass: a results comment on the issue, with the cases passed.
- New cases found during testing are added to the test plans in Perfecta-docs.

TestFlight feedback and bugs found in daily use enter at stage 0, like any other request.

### 8–9. Merge and close

- The PM / Lead posts the merge order on the issue, from [REPOSITORIES.md](REPOSITORIES.md#merge-order), once the review is approved for the latest commit of every pull request and the device tests have passed.
- Device test results name the commits they tested. When commits were added after the tests (review fixes, for example), QA says whether the tests must run again, and why or why not.
- **Only the owner merges.** Agents never merge, never approve their own pull requests, and never push to `development` or `main`.
- After the merge, the PM / Lead closes the issue with a short comment (what shipped, and in which pull requests). Merged branches are deleted when the owner asks.
- A pull request to `development` does not close its issue on its own, because `development` is not the default branch. PerfectaCLI and perfecta-ai are the exception: `development` is their default branch, so their pull requests write `Refs #N`, never `Fixes #N` ([REPOSITORIES.md](REPOSITORIES.md#repos)). Either way, the PM / Lead closes the issue with `## Done`.

## Loop limits

| Loop | Limit | When it is reached |
|---|---|---|
| Peer review ⇄ fixes | 3 rounds for each pull request. No approval after round 3 | The PM / Lead sets `status:blocked` and asks the owner to decide, with a summary of the disagreement and a recommendation |
| Device tests ⇄ reopen | 2 reopens for each issue. A third failure is not reopened | The same. The plan is often what is wrong, so the architect reviews it |
| Plan changes during implementation | Every change to scope, criteria, repos or user-visible behavior | Goes to the owner for approval before the work goes on |

Each role checks the count **before** it acts: the reviewer before a round, QA before a reopen, the developer before asking for another review. The review verdict shows the round number, so the limit is visible to everyone.

## Definitions

**Ready**, before implementation starts:
- the issue has acceptance criteria;
- the analysis is on the issue, and the owner approved the plan;
- the repos, the branch name and the merge order are known;
- for `needs:ux`, the UX decisions are written down.

**Done**, before the review is asked for:
- every acceptance criterion is met, or the issue says why not;
- the build and the tests pass in every repo touched, with the commands written in the pull request;
- there are no new compiler warnings;
- tests cover the new behavior, and a bug fix has a test that fails on the old code;
- the docs, the changelog and the pull request description in Perfecta-docs are updated;
- the commits follow [COMMIT_GUIDELINES.md](COMMIT_GUIDELINES.md);
- the summary comments are on the issue and on the pull requests.

## Accounts

| Action | GitHub account | How |
|---|---|---|
| Commits and pushes | `marioarce` | The remotes use the `github-personal` SSH host. Check `git config user.email` before the first commit |
| Issues, pull requests, analysis, replies, summaries | `marioarce` | The active `gh` account. Check it with `gh api user -q .login` |
| Peer review comments and verdicts | `mario-wic` | Set the token for that command only: `GH_TOKEN="$(gh auth token --user mario-wic)" gh pr review …` |

Never run `gh auth switch` from a session: it changes the account for every other session and terminal. The `mario-wic` account needs access to every repo it reviews ([REPOSITORIES.md](REPOSITORIES.md#setup)).

## Starting a session

Each stage is one prompt to one agent. The prompt names the issue, the pull requests and anything new. The agent reads the rest from GitHub and the docs.

| Stage | Agent | Example prompt |
|---|---|---|
| Triage and analysis | `pm-lead` | "Bug: high CPU on the 2012 Mac. Evidence in `MacBook-2012-tests/09`. Create the issue in Perfecta, then the analysis. No code changes." |
| Implementation | `senior-dev` or `middle-dev` | "The plan on marioarce/Perfecta#33 is approved. Implement it." |
| Peer review | `peer-reviewer` | "Review the pull requests for marioarce/Perfecta#33." |
| Fixes | `senior-dev` or `middle-dev` | "Address the review on marioarce/Perfecta#34 and marioarce/PerfectaRemoteKit#2." |
| Device test results | `qa` | "Results of the 2012 Mac tests for marioarce/Perfecta#33: … Logs in `MacBook-2012-tests/10`." |
| Merge order | `pm-lead` | "The review passed for marioarce/Perfecta#33. Give me the merge order." |

The owner can also run a whole issue through `pm-lead`. It hands off to the other agents and stops at each gate that needs the owner. The peer review is the exception: it always runs in a new session, with the `peer-reviewer` agent and a prompt that names the issue and the pull requests.
