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

A pull request to the default branch closes the issues it names with `Fixes`. So in PerfectaCLI and perfecta-ai, pull requests write `Refs #<n>`, never `Fixes #<n>`, and the PM / Lead closes the issue with `## Done`, as in every other repo.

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
| perfecta-ai | | | No build. Check the links, and check the tool reference against Perfecta-docs `perfecta-ai/TOOLS.md` |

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

## Setup

Once for each machine and account:

- Clone every repo into the same parent folder (see [Layout](#layout)), with remotes on the `github-personal` SSH host.
- Log in to both accounts with `gh auth login`: `marioarce` stays active, and `mario-wic` is used per command.
- Give `mario-wic` access to every private repo it reviews (Settings › Collaborators). Write access lets its approvals count toward branch protection.
- Create the labels once per repo: `ai/agents-tooling/scripts/create-labels.sh` in Perfecta-docs.
