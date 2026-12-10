# Contributing

## Continuous integration

Pull requests and pushes to `main` run the **CI** workflow (`.github/workflows/test.yml`).

| Job | Role |
| --- | --- |
| **Changes** | Runs `scripts/affected-tests.sh` to choose `FULL`, `MATCH` (partial), or `NONE` |
| **Format** | `forge fmt --check`, in parallel with Forge (skipped when mode is `NONE`) |
| **Forge** | `forge build --sizes` plus tests — full suite, affected tests only, or skipped |
| **CI OK** | Always runs; fails only if a required job failed or was cancelled (skipped counts as pass) |

**Pull requests** compare against the PR base: Forge runs only tests reachable in the reverse import graph from changed `.sol` files under `src/` and `test/`. Docs-only PRs return `NONE`; Format and Forge are skipped and **CI OK** still passes.

**Pushes to `main`** use affected tests versus the previous commit (`github.event.before`).

**Merge queue** and **workflow_dispatch** always run the full suite.

**Daily schedule** (`17 3 * * *` UTC): runs the full suite when `main`’s HEAD differs from the last successful scheduled run (safety net for releases and same-day merges). If nothing changed since that run, jobs are skipped and **CI OK** passes.

Releases do **not** trigger a separate full run in CI; the daily job covers `main` when it moves.

`scripts/affected-tests.sh` prints `FULL` when global inputs change (Foundry config, `lib/`, workflows, the selector script, etc.), `NONE` when no relevant files changed, or `--match-path <glob>` for Forge.

Set branch protection’s required status check to **CI OK**.

### Local hooks

Install Git hooks (optional):

```bash
npm run hooks:install
```

The pre-commit hook runs `forge fmt --check` on staged `.sol` files, then affected tests (`FULL` → full suite, `NONE` → skip). Hooks are not installed automatically for npm consumers.

## npm releases

Publishing uses [npm Trusted Publishing](https://docs.npmjs.com/trusted-publishers/) via GitHub Actions (`.github/workflows/publish.yml`, OIDC; no `NPM_TOKEN`).

### Normal release

Push an **annotated semver tag** matching `package.json` (e.g. `v0.7.0`). The workflow checks out that tag, verifies the pack layout, and runs `npm publish` when the version is not already on npm.

### Fallback (manual tag without repushing)

When a version tag already exists but was not published (or `workflow_dispatch` is unavailable), merge a PR that sets **`.github/npm-publish-tag`** to the tag to publish (one line, e.g. `v0.7.0`). A push to `main` that changes only that file triggers the same publish path as dispatch: tag sources, tooling from `main`, then publish.

Do not commit npm tokens. Configure the trusted publisher on npmjs.com for repository `jose-compu/curated-erc`, workflow filename `publish.yml`, with no GitHub Environment unless you add one there too.