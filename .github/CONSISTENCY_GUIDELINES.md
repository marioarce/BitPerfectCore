<!-- Synced from Perfecta-docs (ai/agents-tooling/github). Edit it there, then run ai/agents-tooling/scripts/sync.sh. -->

# Consistency Guidelines

Consistency is the goal. Issues, pull requests, comments, docs and code should read as if one careful team wrote them, whoever wrote each part.

## Writing

The same style everywhere: issues, pull requests, comments, docs, changelogs and commit bodies.

- **Plain English.** Short sentences, simple words, active voice, present tense.
- **Say what the user sees first**, then the cause, then the change.
- **Be exact.** Numbers have units, with a space: `10 s`, `200 ms`, `80 pt`, `44.1 kHz`, `24-bit`. Dates: `2026-12-18`.
- **Name UI elements exactly as the UI shows them**, in bold: **Show channel levels**, **Tint background with artwork color**.
- **Code in backticks**: types, methods, files, paths, commands, settings keys.
- **Mark certainty**: *confirmed* (seen in evidence, code or a test) or *inferred* (still needs a measurement).
- **Structure for scanning**: a TL;DR first when the text is long, bullets for lists, tables for comparisons, bold for the one fact that matters in a paragraph.
- **No filler**: no greetings, praise, apologies or repeated summaries. No emoji, except ✅ ❌ ⚠️ in status tables.
- Keep the spelling already used in the file you edit.

## References

| What | How |
|---|---|
| Issue or pull request, same repo | `#35` |
| Issue or pull request, other repo | `marioarce/PerfectaRemoteKit#2` |
| Commit | First 7 characters, in backticks: `c9a23f4` |
| File | Path from the repo root, in backticks: `Perfecta/Perfecta/RemoteServer.swift` |
| Code location | `RemoteServer.swift:142` |
| Doc in the same repo | A relative link |
| Doc in Perfecta-docs | Its path: Perfecta-docs `music-library/MUSIC_LIBRARY_V1.md` |
| Test case | Its ID from the plan: `DT20-3`, `C4` |
| Evidence folder | Its name, in backticks: `MacBook-2012-tests/09` |

Never link to chat sessions, assistants or tools.

## Issues

- **Title**: `[BUG] `, `[FEATURE] ` or `[TASK] ` and a short sentence that says what the user sees. `[BUG] High CPU use and loud fan on the 2012 Mac (Energy Impact 150+)`.
- **Body**: the sections of the issue form, all filled. Write "None" rather than leaving one empty.
- **Acceptance criteria**: a checklist that someone else can verify.
- **Labels**: see [Labels](#labels).
- **One issue, one problem.** Split an issue that grows a second problem, and link the two.

## Pull requests

- **Title**: `<type>(<scope>): <what changes>`, with the commit types and scopes of [COMMIT_GUIDELINES.md](COMMIT_GUIDELINES.md#message). The text after the colon says what changes for the user or the caller, in lowercase and with no period. Unlike a commit subject, it may be a short phrase rather than a command.
  - Each title says what that pull request changes in its own repo, so the pull requests of one issue usually have different titles: `fix(remote): less CPU when an iPhone reconnects` (Perfecta#34) and `fix(transport): release every connection that ends` (PerfectaRemoteKit#2).
  - The same change made in several repos uses the same title, with no scope: `build: move to the Perfecta Labs bundle ID`.
  - Docs pull requests: `docs: <topic> (<what is inside>)`, for example `docs: box-set notes on one line (library spec, DT20, PR description)`.
- **Body**: the pull request template, all filled. The same text goes to Perfecta-docs `pull-requests/<prefix>-<topic>.md`, and the two are kept in step.
- **One pull request per repo per issue**, all on the same branch name. Each one lists the pull requests it goes with and the merge order.
- **Small**: aim for less than about 500 changed lines. Larger work is split into several issues (each with its own branch and pull requests), not into several pull requests for one issue in the same repo.

## Comments

Every comment starts with a `##` heading that says what kind of comment it is:

| Heading | Who | Where |
|---|---|---|
| `## Analysis: <subject>` | Architect | Issue |
| `## Plan update: <what changed>` | Architect | Issue |
| `## Fix ready for review` / `## Feature ready for review` | Developer | Issue and each pull request |
| `## Peer review, round <n>` | Peer Reviewer | Each pull request, and a short one on the issue |
| `## Review addressed, round <n>` | Developer | Each pull request and the issue |
| `## Device test plan` | QA | Issue |
| `## Device test results: <device>` | QA | Issue |
| `## Reopen: <what failed>` | QA | Pull request |
| `## Merge order` | PM / Lead | Issue |
| `## Done` | PM / Lead | Issue, when it is closed |

- Summaries are bullets, grouped by repo or pull request.
- **Replies to review comments** start with one of these, then one line on what changed or why:
  - `Done in abc1234.`
  - `Not changed:` and the reason.
  - `Question:` and the question.
- **Never leave a review comment without a reply.** The reviewer resolves the thread when satisfied.

### Review severity

Every inline review comment starts with its severity:

| Severity | Meaning | Blocks approval |
|---|---|---|
| `Blocker:` | Wrong behavior, data loss, crash, security problem, broken build or tests, or the change does not do what the issue asks | Yes |
| `High:` | A real problem that should be fixed in this pull request: a missing test, a magic value, a broken rule of the standards, a docs contradiction | Yes |
| `Low:` | Worth fixing, but safe to merge without it | No |
| `Nit:` | Style, wording, naming | No |
| `Question:` | The reviewer needs an answer before deciding | Until answered |

Each finding says what is wrong, why it matters, and a way to fix it.

## Labels

The same labels in every repo, created by `ai/agents-tooling/scripts/create-labels.sh` in Perfecta-docs.

| Group | Labels | Rule |
|---|---|---|
| Type | `bug`, `feature`, `enhancement`, `documentation`, `task` | Exactly one |
| Area | `area:<name>` | Defined per repo, optional |
| Status | `status:triage`, `status:analysis`, `status:ready`, `status:in-progress`, `status:in-review`, `status:changes-requested`, `status:device-testing`, `status:ready-to-merge`, `status:blocked` | Exactly one while the issue is open ([WORKFLOW.md](WORKFLOW.md#stages)) |
| Routing | `needs:ux`, `effort:small` | `needs:ux`: the architect works with the UX/UI specialist. `effort:small`: the middle developer can take it |
| Risk | `risk:high` | Device tests are required before the merge |
| History | `reopened` | Added by QA when device tests send the work back |

`risk:high` applies to changes that touch the bit-perfect audio path, playback, the Perfecta Remote protocol or pairing, the Keychain, energy use, the 2012 Mac, data on disk, or build and signing settings.

## Docs

- **The docs follow the code in the same set of pull requests.** A pull request that makes a doc wrong fixes it.
- **Where things live** is in [REPOSITORIES.md](REPOSITORIES.md#where-things-live). Do not create a second place for the same kind of document.
- Each doc starts with its title and a status line: `Status: draft | approved | implemented, <date>`.
- **Changelogs** follow [Keep a Changelog](https://keepachangelog.com/en/1.0.0/). Under `## [Unreleased]`, each change has a `### <Title> (<Month Year>)` section with a sentence on what the user saw and the issue number, then `#### Added`, `#### Changed` or `#### Fixed` bullets written for the user.
- **Versions** follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html), with tags on `main`.

## Names across the ecosystem

- Product names, always written the same: **Perfecta**, **Perfecta Remote**, **BitPerfectCore**, **PerfectaRemoteKit**, **RoomTone** (the app; the repo is `roomtone`), **Perfecta AI** (the agent features), `perfecta` (the command; the repo is `PerfectaCLI`) and `perfecta-ai` (the repo).
- The same feature has the same name in the code, the UI, the docs, the issues and the changelog. When a name changes, it changes everywhere in the same set of pull requests.

## Keeping it consistent over time

- **The workflow files are versioned like code.** The canonical files live in Perfecta-docs `ai/agents-tooling/github/`, and the public set for perfecta-ai in `ai/agents-tooling/github-public/`. A change to them starts with an issue in Perfecta-docs. On one branch name, edit the canonical files, run `sync.sh`, and open one pull request per repo, Perfecta-docs included. These pull requests only change `.github/` and the contributing docs, so they can merge in any order.
- **Check for drift**: `ai/agents-tooling/scripts/sync.sh --check` compares every repo with the canonical files of the Perfecta-docs branch you have checked out, and lists what is missing, different or left over. For perfecta-ai it also runs the public check ([REPOSITORIES.md](REPOSITORIES.md#public-repo-perfecta-ai)). The reviewer runs it on the pull request's branch when a pull request touches `.github/`.
- **Repo-specific rules** go only in that repo's `.github/copilot-instructions.md`, never in the synced files. perfecta-ai has no such file: its rules are in [REPOSITORIES.md](REPOSITORIES.md#public-repo-perfecta-ai).
- **Learn from each issue.** When an issue closes after more than one review round or a reopen, the PM / Lead adds a `### Lessons` section to the `## Done` comment. When the same lesson shows up twice, it becomes a change to these files.
