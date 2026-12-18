<!-- Synced from Perfecta-docs (ai/agents-tooling/github). Edit it there, then run ai/agents-tooling/scripts/sync.sh. -->

# Coding Standards

How code is written, formatted and structured in every repo of the Perfecta ecosystem, so that anyone can read, review, maintain and secure it in the same way.

Order of precedence:
1. These standards.
2. The repo's own rules: `.github/copilot-instructions.md` and its `CONTRIBUTING.md`.
3. The [Swift API Design Guidelines](https://www.swift.org/documentation/api-design-guidelines/).

When a file already does something differently, keep the file consistent in the lines you touch. Do not reformat code you are not changing: fix it in its own `style:` or `refactor:` commit.

## 1. Naming

- **No abbreviations.** Write `index`, `count`, `configuration`, `button`, `message`, `temporary`, `previous`. Not `idx`, `cnt`, `cfg`, `btn`, `msg`, `tmp`, `prev`.
  - Allowed: acronyms that are better known than their long form (`URL`, `ID`, `UI`, `API`, `CPU`, `USB`, `DAC`, `PCM`, `DSD`, `FLAC`, `JSON`, `UUID`), and the domain terms in BitPerfectCore's `GLOSSARY.md`.
  - Acronyms follow Swift casing: `deviceID`, `sourceURL`, `urlSession`.
- **No single-letter names**, except `$0` in a one-line closure and the coordinates `x`, `y`, `z` in geometry.
- **Names say what, not how.** `pendingConnections`, not `array2`. Types are nouns, methods are verb phrases, and Booleans read as assertions: `isPlaying`, `hasArtwork`, `shouldRetry`, `canPair`.
- **Units in names** when the type does not carry them: `retryDelaySeconds`, `bufferSizeFrames`, `noteMinimumWidthPoints`. Use `TimeInterval` or `Duration` for time.
- **One term for one thing**, across the code, the UI, the docs and the issues. Use the words the UI shows and the glossary uses. Do not add synonyms.
- **Files** are named after their main type: `RemoteServer.swift` holds `RemoteServer`.

## 2. One statement per line

- **One statement per line.** No `;` between statements.
- **One declaration per line**: not `let width = 10, height = 20`.
- **One action per line** in a chain or a condition. Break long chains, one call per line, with the dot at the start of the line.
- The only one-line block allowed is an early exit with nothing else in it: `guard let track else { return }`.
- **No nested ternaries.** A ternary is fine for a simple value choice. Otherwise use `if` or `switch`.

## 3. No hard-coded or magic values

- **Every number, duration, size, limit, color, key and threshold has a name**, as a `static let` with a type, close to where it is used. Group related ones in a nested `enum` (`Layout`, `Timing`, `Limits`).

  ```swift
  private enum Limits {
      /// An iPhone welcomed this many times within `welcomeWindow` has to wait.
      static let welcomesPerWindow = 5
      static let welcomeWindow: TimeInterval = 10
  }
  ```

- **Shared values live in one place**: design values in the design system (`DesignSystem.swift` in Perfecta, `Design/` in PerfectaRemoteKit), metadata keys in their constants file, and user-facing text in the messages file (`UserMessages.swift` in Perfecta) or the string catalog (`Localizable.xcstrings` in Perfecta Remote). Look before adding a new one.
- **Strings that are keys** (`UserDefaults`, Keychain, notifications, protocol messages) are constants, never repeated literals.
- **No paths, hosts, ports, bundle IDs, team IDs or account names in code.** They come from the bundle, the build settings or the settings.
- The doc comment of a constant explains where its value comes from when the value was measured or tuned (for example "tuned on the 2012 Mac").
- Allowed literals: `0`, `1` and `-1` as identities or index steps, `""`, `true` and `false`, and values inside tests that read better inline.

## 4. Structure

- **Small units.** A function does one thing and fits on one screen (about 40 lines). A type has one responsibility. Split when a name needs "and".
- **Order inside a type:** constants, stored properties, initializers, public or internal methods, private methods. Group with `// MARK: -`.
- **Protocol conformances** go in their own `extension`, one per protocol.
- **Access control:** the narrowest that works. `private` by default, `final` classes unless they are designed for subclassing, and `public` only for the API of a package.
- **Early exit** with `guard`, so the main path is not nested. At most three levels of nesting.
- **Value types first** (`struct`, `enum`). `let` before `var`. No global mutable state.
- **Dependencies are passed in** (initializer or parameter), not reached through singletons, so the code can be tested. Existing singletons stay until a change has a reason to replace them.
- **No new third-party dependency** without an issue and the architect's approval. Prefer Apple's frameworks.

## 5. Safety and errors

- **No force unwraps, `try!` or `as!`** outside tests. When an invariant makes one safe, a comment says why.
- **No silent `try?`.** Handle the error, or log it with its context, unless the failure is expected and harmless, and then a comment says so.
- **Errors are typed** (`enum … : Error`) with cases that say what went wrong. Messages for the user come from the messages file and say what the user can do.
- **Log through the repo's logger** (`AppLog` and `DiagnosticLog` in Perfecta), with the right category and level. No `print` outside the CLI and scripts.
- **Never log** secrets, tokens, pairing codes or Keychain contents.
- **Input from outside is untrusted**: files, tags, network messages from Perfecta Remote, settings from disk. Check sizes, ranges and types, and use timeouts for anything that waits.

## 6. Concurrency, audio and energy

- **The main thread only updates the UI.** No file, network, Keychain or database work on it.
- **The audio render thread never allocates, locks, logs, waits or calls Objective-C.** It reads only from lock-free or preallocated memory.
- **Coalesce updates.** Several changes in a burst become one update with the latest value on the main thread (see `MainActorRelay` in Perfecta).
- **Timers and animations stop when nobody sees them**, have a tolerance, and run no faster than needed. Energy matters on the 2012 Mac: see `performance/ENERGY_ANALYSIS.md` in Perfecta-docs.
- **`[weak self]`** in escaping closures that can outlive their owner. Every observer, timer and connection that is started is also stopped or cancelled.
- **Compatibility:** macOS 10.15 and iOS 17 are the minimums. Guard newer APIs with `#available` and keep a working path for the minimum.

## 7. Comments and documentation

- **`///` doc comments** on every `public` API of a package and on every non-obvious `internal` type or method. Say what it does, its parameters, what it throws, and its threading rules.
- **Comments explain why**, not what the code already says.
- **No commented-out code.** Git keeps the history.
- **No `TODO` without an issue:** `// TODO(#123): …`.
- **Code, comments and docs agree.** A change that makes a doc wrong fixes the doc in the same set of pull requests.

## 8. Tests

- **Every behavior change has a test.** A bug fix has a test that fails on the old code.
- **Names say the behavior** as a sentence: `testTracksWithoutTwinsGetNoNote`, `testAfterForgettingEverythingIsSentAgain`.
- **Given, When, Then**, in that order, separated by blank lines.
- **Deterministic unit tests:** no real sleeps, clocks, network or audio hardware. Inject the clock and the connection. When something needs real hardware, it goes to the device test plans in Perfecta-docs.
- **Bounded integration tests**, where the real thing is what is being tested (TLS and WebSocket on 127.0.0.1 in PerfectaRemoteKit): loopback only, short timeouts, and everything opened is closed at the end.
- **Independent:** a test sets up and cleans up its own state, and can run alone and in any order.
- The test suite passes, with no new warnings, before a review is asked for.

## 9. Formatting

- Xcode's defaults: 4 spaces, no tabs. Lines up to 120 characters.
- Multi-line collections and argument lists: one item per line, with a trailing comma.
- No trailing spaces. Each file ends with one newline.
- `import` lines sorted, with no unused imports.
- **No new compiler warnings.** A warning that cannot be fixed gets a comment that says why.

## 10. Security and privacy

- **No secrets in the repos**, the logs or the diagnostics. Credentials go in the Keychain.
- **No telemetry, no tracking, no ads.** The user's library and listening stay on their devices.
- **Least privilege:** entitlements, sandbox exceptions and permissions only when a feature needs them, with the reason in the pull request.
- **Network code** (Perfecta Remote) authenticates the peer, validates every message, limits sizes and rates, and closes what it opens.
- **Diagnostics the user shares** hold only what is needed to understand the problem.

## 11. Markdown (docs and comments on GitHub)

- One `#` title per file, then `##` sections. No skipped heading levels.
- Code, identifiers, file paths and commands in backticks. Commands in fenced blocks with a language.
- Tables for comparisons, bullets for lists, numbered lists for steps.
- Relative links between docs in the same repo. Full links to other repos.
- The writing style is in [CONSISTENCY_GUIDELINES.md](CONSISTENCY_GUIDELINES.md#writing).

## Review checklist

The reviewer checks, and the developer checks first:

- [ ] Names have no abbreviations, and the terms match the UI and the docs
- [ ] One statement per line
- [ ] No magic values. Constants are named, typed and in the right place
- [ ] No force unwraps or silent `try?`. Errors are handled and logged
- [ ] Nothing slow on the main thread. Nothing that allocates or locks on the audio thread
- [ ] Every timer, observer and connection that starts also stops
- [ ] Works on macOS 10.15 / iOS 17
- [ ] Tests for the new behavior. A bug fix has a test that fails on the old code
- [ ] No new warnings
- [ ] Docs and changelog updated
- [ ] No secrets or personal data. Outside input is validated
