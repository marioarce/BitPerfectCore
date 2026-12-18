# BitPerfectCore

BitPerfectCore is a Swift package for bit-perfect audio playback on macOS through Core Audio. It plays lossless files at their native sample rate and bit depth, in exclusive mode, with no processing, and it reports honestly whenever the output forces a change. Perfecta is built on it. It also ships a CLI (`BitPerfectCLI`).

## How we work

Every task follows `.github/WORKFLOW.md`: issue first, analysis before code, one branch name across repos, file-by-file commits, a peer review in a separate session, device tests by the owner, and merges only by the owner. Use the agent for your role (`.github/agents/`) and the shared skills (`.github/skills/`).

Always follow:
- `.github/CODING_STANDARDS.md`
- `.github/COMMIT_GUIDELINES.md`
- `.github/CONSISTENCY_GUIDELINES.md`
- `.github/REPOSITORIES.md` (build and test commands, dependencies, merge order)

## Stack

- Swift 5.9 package, macOS 10.15 or later. Core Audio (AUHAL), a C target for atomics (`CBitPerfectAtomics`).
- Used by Perfecta from `../Perfecta` as a local package: a change here is merged before the Perfecta change that needs it.

## Build and test

```bash
swift build
swift test
swift test --filter <TestClass>
```

Quit Perfecta before `swift test`: it holds the audio output in exclusive mode.

## Layout

- `Sources/BitPerfectCore/`: `Core`, `Decoder`, `Device`, `Engine`, `Playlist`, `Renderer`.
- `Sources/BitPerfectCLI/`: the command-line player.
- `Sources/CBitPerfectAtomics/`: lock-free primitives for the render thread.
- `Tests/BitPerfectCoreTests/`.
- Docs at the root: `ARCHITECTURE.md`, `GLOSSARY.md`, `TESTING.md`, `DEVNOTES.md`, `CHANGELOG.md`.

## Rules for this repo

- **Bit-perfect is the product.** No processing, mixing, dithering, resampling by choice or volume change in the audio path. Downsampling happens only when the output forces it, and it is reported.
- **Real-time safety.** The render callback only copies memory from the lock-free ring buffer. It never allocates, locks, logs, waits or calls Objective-C.
- **Honest status.** Every difference between the file and the output is reported through the public API, never hidden.
- **Public API** has `///` docs on every symbol. A breaking change needs `BREAKING CHANGE:` in the commit footer and a matching change in Perfecta.
- **Words** come from `GLOSSARY.md`.
- **Hardware.** Behavior that depends on a real DAC goes into the hardware test plan in Perfecta-docs `testing/`, not only into unit tests.

## Docs

- The definitions and earlier analyses live in `../Perfecta-docs` and the internal notes in `../BitPerfectCore-docs`.
- Pull request descriptions go to Perfecta-docs `pull-requests/bpc-<topic>.md`.
