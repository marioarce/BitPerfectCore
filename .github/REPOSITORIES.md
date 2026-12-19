<!-- Synced from Perfecta-docs (ai/agents-tooling/github). Edit it there, then run ai/agents-tooling/scripts/sync.sh. -->

# Repositories

The repos of the Perfecta ecosystem, how to build and test each one, and the order in which their pull requests are merged.

## Layout

All repos are cloned side by side in one parent folder. Several Xcode projects use the packages through relative paths, so the folder names must match the repo names.

```
<parent>/
├── Perfecta/              macOS player
├── PerfectaRemote/        iPhone remote
├── BitPerfectCore/        Swift package: bit-perfect audio engine
├── PerfectaRemoteKit/     Swift package: Perfecta Remote protocol and transport
├── roomtone/              macOS ambient visualizer
├── PerfectaCLI/           Swift package: the `perfecta` command and agent connector
├── Perfecta-docs/         specs, analyses, test plans, pull request descriptions
├── BitPerfectCore-docs/   BitPerfectCore internal notes and marketing drafts
└── perfecta-ai/           Perfecta AI Skills, tool reference, guides and releases (public from v1)
```

An agent working in one repo reads the others through `../<repo>`.

## Repos

| Repo | Kind | Stack | Minimum OS | Pull requests go to | Depends on |
|---|---|---|---|---|---|
| [Perfecta](https://github.com/marioarce/Perfecta) | macOS app | Swift, SwiftUI and AppKit, Xcode 26.2 | macOS 10.15 | `development` | BitPerfectCore (`../../BitPerfectCore`), PerfectaRemoteKit (`../../PerfectaRemoteKit`) |
| [PerfectaRemote](https://github.com/marioarce/PerfectaRemote) | iOS app | Swift, SwiftUI | iOS 17 | `development` | PerfectaRemoteKit (`../PerfectaRemoteKit`) |
| [BitPerfectCore](https://github.com/marioarce/BitPerfectCore) | Swift package and CLI | Swift 5.9, Core Audio | macOS 10.15 | `development` | |
| [PerfectaRemoteKit](https://github.com/marioarce/PerfectaRemoteKit) | Swift package | Swift 5.9, Network.framework | macOS 10.15, iOS 17 | `development` | |
| [roomtone](https://github.com/marioarce/roomtone) | macOS app | Swift, AppKit and Core Animation (no SwiftUI) | macOS 10.15 | `development` | |
| [PerfectaCLI](https://github.com/marioarce/PerfectaCLI) | Swift package and command-line tool | Swift 5.9 | macOS 10.15 | `development` | PerfectaRemoteKit (`../PerfectaRemoteKit`) |
| [Perfecta-docs](https://github.com/marioarce/Perfecta-docs) | Docs | Markdown | | `main` | |
| [BitPerfectCore-docs](https://github.com/marioarce/BitPerfectCore-docs) | Docs | Markdown | | `main` | |
| [perfecta-ai](https://github.com/marioarce/perfecta-ai) | Docs and Skills | Markdown | | `development` | |

`main` is the default branch of every repo except PerfectaCLI and perfecta-ai, whose default branch is `development` (owner decision, marioarce/Perfecta#38). In the code repos and in those two, `main` gets only release merges from `development`, with the version tags.

Pull requests in every repo write `Refs #<n>` (or `Refs marioarce/<repo>#<n>`), never `Fixes #<n>`. A pull request to the default branch (`main` in Perfecta-docs and BitPerfectCore-docs, `development` in PerfectaCLI and perfecta-ai) would close the issue on merge with `Fixes`, before the other pull requests of the issue are merged and before `## Done`. The PM / Lead closes every issue with `## Done` (PM / Lead decision, 2026-12-18, owner to confirm at the merge).

## Build and test

Run the commands from the repo root. A pull request states the commands it ran and their results.

| Repo | Build | Test | Notes |
|---|---|---|---|
| Perfecta | `xcodebuild -project Perfecta/Perfecta.xcodeproj -scheme Perfecta -destination 'platform=macOS' build` | `xcodebuild test -project Perfecta/Perfecta.xcodeproj -scheme Perfecta -destination 'platform=macOS'` | Builds the packages from the sibling folders, so check out the same branch there when a change spans repos. The 2012 Mac build: `scripts/build-2012.sh` |
| PerfectaRemote | `xcodebuild -project PerfectaRemote.xcodeproj -scheme PerfectaRemote -destination 'generic/platform=iOS Simulator' build` | `xcodebuild -project PerfectaRemote.xcodeproj -scheme PerfectaRemote -destination 'platform=iOS Simulator,name=iPhone 17' test` | Use a simulator that is installed (`xcrun simctl list devices available`) |
| BitPerfectCore | `swift build` | `swift test` | Quit Perfecta first: it holds the audio output in exclusive mode |
| PerfectaRemoteKit | `swift build` | `swift test` | |
| roomtone | `xcodebuild -project src/macOS/RoomTone.xcodeproj -scheme RoomTone -destination 'platform=macOS' build` | `xcodebuild test -project src/macOS/RoomTone.xcodeproj -scheme RoomTone -destination 'platform=macOS'` | |
| PerfectaCLI | `swift build` | `swift test` | No package yet: the first one comes with the first feature. Builds PerfectaRemoteKit from the sibling folder, so check out the same branch there when a change spans both. Runs on macOS 10.15 (the 2012 Mac) |
| Perfecta-docs, BitPerfectCore-docs | | | No build. Check the links and the facts against the code |
| perfecta-ai | | | No build. Check the links, and check the tool reference against Perfecta-docs `perfecta-ai/TOOLS.md`. Every pull request passes the [public check](#public-repo-perfecta-ai) |

When a test needs something the session cannot give (a password prompt, a real device, the audio hardware), say so in the pull request and leave the case to the owner's device tests.

## Changes across repos

- One issue, one branch name, used in every repo it touches.
- One pull request per repo. Each pull request says which pull requests it goes with.
- The issue lives in the repo where the user sees the problem. The other pull requests link to it as `marioarce/<repo>#<number>`.

## Merge order

Merge the packages before the apps that use them, and the docs last:

1. **BitPerfectCore** and **PerfectaRemoteKit** (packages)
2. **Perfecta**, **PerfectaRemote**, **roomtone** and **PerfectaCLI** (apps and the command-line tool)
3. **perfecta-ai**, **Perfecta-docs** and **BitPerfectCore-docs** (docs)

When two pull requests in the same step depend on each other, the analysis says which goes first. The PM / Lead posts the final order on the issue before the owner merges.

## Where things live

| What | Where |
|---|---|
| Specs, designs, analyses | Perfecta-docs, in the folder for the area (`music-library/`, `performance/`, `iPhone-companion-app/`…) |
| Pull request descriptions | Perfecta-docs `pull-requests/<prefix>-<topic>.md`, prefixes `perfecta-`, `perfecta-remote-`, `bpc-`, `remotekit-`, `roomtone-`, `cli-` (PerfectaCLI), `ai-` (perfecta-ai) |
| Desk and hardware test plans | Perfecta-docs `testing/` |
| Release and TestFlight | Perfecta-docs `release/` |
| Changelog | `CHANGELOG.md` in each code repo (Perfecta: `docs/CHANGELOG.md`) |
| Developer docs for one repo | That repo (`docs/`, `README.md`, `CONTRIBUTING.md`) |
| This workflow and its rules | Perfecta-docs `ai/agents-tooling/`, synced into each repo's `.github/` |

## Public repo: perfecta-ai

perfecta-ai holds the Perfecta AI Skills, the tool reference, the guides and the releases. It is private until the owner approves its first version (AI-14), then the owner makes it public. Making a repo public publishes its files and its whole history, and also its issues, pull requests, review comments and releases. A slip can only be taken back by rewriting history, so these rules apply from the first push.

- **What it gets.** Only the public set of workflow files, Perfecta-docs `ai/agents-tooling/github-public/` (the issue forms and the pull request template), and its own `CONTRIBUTING.md` and `SECURITY.md` at the root. Never the agents, the skills, these rules or a repo instructions file. Its rules are this section.
- **Where to work from.** Start the session in Perfecta-docs or PerfectaCLI, and name perfecta-ai in the prompt.
- **Where its work is tracked.** In an issue in Perfecta-docs (in PerfectaCLI for PerfectaCLI's own work packages), never in perfecta-ai. Its pull requests and commits reference that issue: `Refs marioarce/Perfecta-docs#<n>`, or `Refs marioarce/PerfectaCLI#<n>` for AI-13's pull request, whose issue is in PerfectaCLI. perfecta-ai's own issues are for outside reports only.
- **What never goes there.** Nothing from Perfecta-docs `perfecta-ai/PERFECTA_AI_DEFINITION.md` §9.1: the database engine, schema, file names or row IDs; file system paths above a place, user names, disk names; keys, tokens, secrets and pairing codes. None of the private repos' internals either: file paths inside them, the owner's machines, devices and test folders, the SSH host, the workflow's own files. Private issues and pull requests are referenced only as `marioarce/<repo>#<n>`. This covers the files, commit messages, ref names, pull request titles and bodies, review comments, issues and release notes.
- **Commit author.** Commits use the owner's GitHub no-reply address, set in perfecta-ai's own git config before the first commit (`git -C perfecta-ai config user.email <no-reply address>`).
- **The public check.** Every pull request to perfecta-ai passes `ai/agents-tooling/scripts/sync.sh --check perfecta-ai`, run from Perfecta-docs by the developer before each push and by the reviewer. Besides the drift check, it scans the files and their names, every object a ref reaches (each version of each file and folder, each commit with its message and its author and committer names, each tag with its message and tagger name, and objects that only a tag points to) and the ref names, of the local repo and of a fresh mirror of GitHub (pull request refs included), against a list of private terms kept in Perfecta-docs. It reads binary files as text too, with NUL bytes removed, so strings in binaries and UTF-16 text are read. It also checks every author, committer and tagger address. It needs GitHub, and fails when it cannot reach it. The review verdict states the result: `**Public check:** passed`.
- **Binary files are checked by hand.** A text scan cannot see what an image shows, nor all of a file's metadata, nor text that is compressed or encoded. A file counts as binary when it holds a NUL byte, is not valid UTF-8, holds `;base64,` (an embedded file, as in an SVG with an embedded image or a data URI), or is a PDF (`%PDF-` in its first 1,024 bytes). That covers images, SVG files with embedded images, PDFs, archives, UTF-16 text, text in other encodings and any text file with a base64 data URI. A plain SVG or other UTF-8 text is scanned like any text file. The public check fails on every binary file, in the files or anywhere in the history, until a person has opened it, checked its metadata (EXIF and other image data, PDF properties, the names inside an archive) and added its blob ID to Perfecta-docs `ai/agents-tooling/scripts/public-binaries.txt`. The developer adds it on the issue's branch, and the reviewer checks each new entry again by hand. A changed file has a new blob ID, so it is checked again.

Where each kind of text goes:

| Text | Where | Rule |
|---|---|---|
| The work-package issue, with its analysis, `## Plan update`, `## Fix ready for review`, `## Review addressed`, `## Peer review, round <n>` summary, device test plan and results, `## Merge order` and `## Done` | The issue in Perfecta-docs (in PerfectaCLI for its own work packages) | Private. May cite Perfecta files and lines, the machines, the device tests and the database |
| Pull request title and body | perfecta-ai | Public. `Refs marioarce/Perfecta-docs#<n>` (`Refs marioarce/PerfectaCLI#<n>` for AI-13). `Goes with:` gives references only. Test commands and device details from the private repos go in the summary on the issue |
| Pull request description file | Perfecta-docs `pull-requests/ai-<topic>.md` | The same text as the public body, so the public rule applies. Private notes go on the issue |
| Commit messages | perfecta-ai | Public. Footer `Refs marioarce/Perfecta-docs#<n>` (`Refs marioarce/PerfectaCLI#<n>` for AI-13) |
| Peer review | Inline comments and the verdict on the pull request; the full summary on the issue | Public on the pull request. A finding that needs private detail (a Perfecta file and line, a machine, a device test) is written in full on the issue. The inline comment says what to change in public words, and names the finding by its ID |
| Replies to review comments, and `## Review addressed` | Replies on the pull request; the summary on the issue | Public on the pull request: `Done in <sha>.` and one line in public words |
| QA reopen | A short `## Reopen: <what failed>` on the pull request; the steps, devices and logs on the issue | Public on the pull request |
| Outside reports | perfecta-ai issues, from its public forms | Public. The PM / Lead triages there in public words, and tracks the work in a linked issue in Perfecta-docs or in the repo of the cause (Perfecta, PerfectaCLI). The public issue gets only that reference, and closes with a short public comment on what shipped, not `## Done` |
| Release notes and assets | perfecta-ai releases, published by the owner | Public. Before the repo goes public, AI-14 runs the same term list over every issue, pull request, comment and release |

## Setup

Once for each machine and account:

- Clone every repo into the same parent folder (see [Layout](#layout)), with remotes on the `github-personal` SSH host.
- Log in to both accounts with `gh auth login`: `marioarce` stays active, and `mario-wic` is used per command.
- Give `mario-wic` access to every private repo it reviews (Settings › Collaborators). Write access lets its approvals count toward branch protection.
- Create the labels once per repo: `ai/agents-tooling/scripts/create-labels.sh` in Perfecta-docs.
