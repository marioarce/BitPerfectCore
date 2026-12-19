<!-- Synced from Perfecta-docs (ai/agents-tooling/github). Edit it there, then run ai/agents-tooling/scripts/sync.sh. -->
<!-- Title: "<type>(<scope>): <what changes>", for example "fix(remote): less CPU when an iPhone reconnects". Docs: "docs: <topic> (<what is inside>)". See CONSISTENCY_GUIDELINES.md. -->

## <Short title of the change>

Fixes #<issue>. <!-- Or "Refs marioarce/<repo>#<issue>" when the issue lives in another repo. In PerfectaCLI, "Refs #<issue>": "Fixes" would close the issue on merge. -->

Goes with: <!-- the other pull requests for the same issue, or "None". -->

<!-- What the user saw, the cause, and what this pull request changes, in a few sentences. Link the analysis on the issue. -->

### Changes
- **<Area>** (`<File or Type>`): <what changes, for the user or the caller>.
-

### Tests
| Command | Result |
|---|---|
| `<build command>` | ✅ |
| `<test command>` | ✅ <passed>/<total> |

- New tests: <what they cover>. <!-- For a bug: "Fails on the old code with …" -->
- Not covered by unit tests, left to the device tests: <cases, or "None">.

### Device tests
<!-- Cases from Perfecta-docs testing/HARDWARE_TEST_PLAN.md or DESK_TEST_PLAN.md, the devices, and the results when known. "Not needed" only without risk:high. -->
- [ ] <Case ID>: <what to check> (<device>)

### Docs
- Perfecta-docs: <docs changed, or "None">
- Description: Perfecta-docs `pull-requests/<prefix>-<topic>.md`
- Changelog: <entry added, or why not>

### Merge order
<!-- When there is more than one pull request. -->
1.

### Checklist
- [ ] The acceptance criteria on the issue are met
- [ ] The build and the tests pass, with no new warnings
- [ ] `.github/CODING_STANDARDS.md` followed, and self-review done
- [ ] `.github/COMMIT_GUIDELINES.md` followed: no bulk commits
- [ ] Works on the minimum OS (macOS 10.15 / iOS 17)
- [ ] Docs, changelog and the pull request description in Perfecta-docs updated
- [ ] UI changes: screenshots below, checked against the UX decisions, VoiceOver checked

### Screenshots
<!-- UI changes only: before and after. -->
