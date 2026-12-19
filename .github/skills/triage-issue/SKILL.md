---
name: triage-issue
description: Create a GitHub issue in a Perfecta ecosystem repo from a request, a device test result or TestFlight feedback. Checks for duplicates, follows the bug, feature or task form, writes acceptance criteria, and sets the labels. Use when a new bug, feature or task has to be recorded.
---
<!-- Synced from Perfecta-docs (ai/agents-tooling/github). Edit it there, then run ai/agents-tooling/scripts/sync.sh. -->

# Triage an issue

## 1. Pick the repo

The repo where the user sees the problem: Perfecta for the Mac player, PerfectaRemote for the iPhone app, and so on ([REPOSITORIES.md](../../REPOSITORIES.md)). When the cause is probably in a package, the issue still goes where the user sees it, and the other repos are listed in it.

Never file work in perfecta-ai. Its work is tracked in Perfecta-docs (or in PerfectaCLI), and its own issues are outside reports, triaged there in public words ([REPOSITORIES.md](../../REPOSITORIES.md#public-repo-perfecta-ai)).

## 2. Look for duplicates

```bash
gh issue list -R marioarce/<repo> --state all --search "<key words>" --limit 20
```

If one matches, comment on it with the new information instead (reopen it if it was closed and the problem is back). Stop there.

## 3. Write the body

Use the sections of the form that fits, from `.github/ISSUE_TEMPLATE/` (`bug.yml`, `feature.yml` or `task.yml`). Each `label:` in the form becomes a `## <label>` heading, in the same order. Fill every section, and write "None" when there is nothing.

- **Title**: `[BUG] `, `[FEATURE] ` or `[TASK] ` plus a short sentence that says what the user sees.
- **Bug**: steps that someone else can follow; measurements in a table; the full environment (app version and build, OS, hardware, audio device and format, the iPhone and the Remote version when relevant).
- **Acceptance criteria**: a checklist that someone else can verify. Measurable when possible ("Energy Impact stays under 10 on the 2012 Mac while playing with the channel levels on").
- **Evidence**: name every folder and file. If the owner will attach screenshots or logs by hand, write "Attached below" and say so to the owner.
- **Additional context**: related issues and pull requests as full references, and what was already tried.
- Write in the style of [CONSISTENCY_GUIDELINES.md](../../CONSISTENCY_GUIDELINES.md#writing). Report what was observed. The analysis comes later.

Write the body to a temporary file outside the repo, then create the issue:

```bash
gh api user -q .login   # must be marioarce
gh issue create -R marioarce/<repo> \
  --title "[BUG] <sentence>" \
  --body-file "$TMPDIR/issue-body.md" \
  --label bug --label status:triage
```

## 4. Labels

Add the ones that apply ([CONSISTENCY_GUIDELINES.md](../../CONSISTENCY_GUIDELINES.md#labels)):

```bash
gh issue edit <number> -R marioarce/<repo> --add-label "area:<name>,needs:ux,risk:high"
```

- One type: `bug`, `feature`, `enhancement`, `documentation` or `task`.
- `area:` when the repo has area labels (`gh label list -R marioarce/<repo>`).
- `needs:ux` when the interface changes. `effort:small` only after the analysis confirms it. `risk:high` for the areas listed in the guidelines.
- If a label is missing in the repo, say so: `create-labels.sh` in Perfecta-docs has not been run there yet.

## 5. Report

Give the owner the issue link, the labels, the team you suggest, and what the owner should attach. Then move to `status:analysis` and hand off to the architect.
