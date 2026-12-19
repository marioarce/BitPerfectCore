<!-- Synced from Perfecta-docs (ai/agents-tooling/github). Edit it there, then run ai/agents-tooling/scripts/sync.sh. -->

# Commit Guidelines

Rules for branches, commits and pushes in every repo of the Perfecta ecosystem. They apply the same way to people and to agents.

## Branches

- Branch from an up-to-date base: the branch in the **Pull requests go to** column of [REPOSITORIES.md](REPOSITORIES.md#repos) (`development`, or `main` in Perfecta-docs and BitPerfectCore-docs).

  ```bash
  git checkout development
  git pull --ff-only
  git checkout -b fix/remote-connection-leak
  ```

- Name: `<type>/<short-description>`, in lowercase kebab case, using the commit types below. Examples: `fix/box-set-notes`, `feature/reconnect-backoff`, `docs/match-the-code`, `chore/perfecta-labs-bundle-id`. `feature/` is used for `feat` work.
- One issue, one branch name. Use the same name in every repo the issue touches.
- Never commit to `development` or `main` directly. Never force-push them.

## Message

[Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/):

```
<type>(<scope>): <subject>

<body>

Refs #<issue>
```

### Type

| Type | For |
|---|---|
| `feat` | New behavior the user or a caller can see |
| `fix` | A bug fix |
| `perf` | Faster or lighter, with the same behavior |
| `refactor` | A code change with no change in behavior |
| `test` | Tests only |
| `docs` | Docs, comments and the changelog only |
| `build` | Project files, build settings, packages, signing |
| `ci` | CI workflows |
| `chore` | Anything else that does not change the product (tooling, repo housekeeping) |
| `revert` | Undo an earlier commit: `revert: <subject of the reverted commit>` |

### Scope

- The area of the code, in lowercase kebab case: `library`, `player`, `remote`, `transport`, `metadata-editor`, `levels`, `changelog`.
- Reuse the scopes already in the history (`git log --format=%s | cut -d: -f1 | sort | uniq -c`). Add a new scope only for a new area.
- Leave the scope out only when the change has no single area.

### Subject

- Say what changes for the user or the caller, not how the code does it: `fix(library): keep a dash between digits as a range in folder names`.
- Imperative mood, starts in lowercase, no period at the end, at most 72 characters.
- Plain words. No vague subjects: `fix stuff`, `updates`, `wip`, `address review`.

### Body

- Optional. Add it when the reason is not obvious from the subject.
- Explains why, and what the reader would not guess. Wrap at 72 characters.
- Bullets are fine for several related points.

### Footer

- `Refs #35` for an issue in the same repo, `Refs marioarce/Perfecta#33` for one in another repo.
- `BREAKING CHANGE: <what breaks and what to do>` for a change that breaks callers (public API of a package, the Remote protocol, settings or data on disk).
- No other footers. No `Co-authored-by` or `Generated-by` lines for tools.

## Granularity

**No bulk commits.** Commit file by file, or by a group of files with the same purpose.

- One commit is one logical change. Someone should be able to revert it alone.
- A group is files that only make sense together: a type and the call sites of its renamed method; a new view and its asset.
- A usual order for one change: the production code, then its tests, then the docs, then the changelog.

  ```
  fix(library): keep a dash between digits as a range in folder names
  test(library): cover a dash between digits in a box set's folder name
  docs(changelog): note that a dash between digits stays a range
  ```

- Formatting or renames go in their own `style:` or `refactor:` commit, never mixed with a behavior change.
- Each commit should build. Tests may be added in the next commit.
- Stage explicit paths (`git add <path>`). Never `git add .` or `git add -A`: they pick up files that do not belong.

## During review

- Fixes for review comments are new commits on the same branch. Do not amend, squash or force-push a branch under review: the reviewer reads the new commits.
- Each reply to a review comment names the commit that addressed it: `Done in abc1234.`
- Before the review starts, the author may tidy their own branch. After it starts, the history stays as it is.

## Merging

- Only the owner merges, on GitHub, with a merge commit (not squash), so the commit history stays readable.
- Merge in the order the PM / Lead gives on the issue ([REPOSITORIES.md](REPOSITORIES.md#merge-order)).

## Identity

- Commit as `marioarce`. Before the first commit in a repo, check `git config user.name` and `git config user.email`. In perfecta-ai, the email is the owner's GitHub no-reply address ([REPOSITORIES.md](REPOSITORIES.md#public-repo-perfecta-ai)).
- Push through the `github-personal` SSH host (`git remote -v` shows `git@github-personal:marioarce/<repo>.git`).

## Never

- Never mention AI tools, assistants, models or chat sessions, and never link to them. This covers commits, branches, issues, pull requests, comments, docs and code comments. Describe the change, not who or what wrote it. The only exception is the workflow files themselves (`ai/agents-tooling/` and the files synced from it), which define the roles.
- Never commit secrets, tokens, certificates, provisioning profiles or personal data.
- Never commit build output or machine files: `.build/`, `DerivedData/`, `xcuserdata/`, `.DS_Store`, `.vscode/`.
- Never commit commented-out code or debugging leftovers.
- Never rewrite pushed history on `development` or `main`.
