## Summary

Replaces the repository's path filter and result check with Buildlib's `ci-filter` action. The `changes` job runs `mode: changes` on the existing table `scripts/ci/changed-paths.txt` (unchanged apart from one comment line); `linux-evidence` runs `mode: aggregate` on `toJSON(needs)`. Deleted: `scripts/ci/changes.sh`, `scripts/ci/aggregate.sh`, `scripts/ci/test-changes.sh`. Added: `scripts/ci/test-table.sh`, which runs the real table through the action's `paths` mode and is now a step of the `changes` job. `actions.lock` gains the ci-filter entry, regenerated with `gh actions-lock`.

## Why

The same three decisions were repeated in shell per repository. `test-changes.sh` was run by no workflow or Makefile target, so neither the table nor the aggregator was proved in CI; the shared action has its own tests and the table test now runs on every run.

## Verification

- Equivalence: the old `changes.sh paths` and `ci-filter paths` were each run on every path alone, for all 20000 paths (every tracked path at main, plus those touched in the last 200 commits, merges included; the latter are all among the tracked ones). 0 differences: 19985 select `code`, 15 do not, in both.
- Unknown path, an unreachable base, a new branch and dispatch all run everything (`ci-filter` `action` entry, run locally): unknown path `brand-new-file.xyz` gives `code=true`; `CHANGES_BEFORE=1111...` and an all-zero `before` (new branch) give `code=true`, "the push does not land on the tip it replaced"; `workflow_dispatch` gives `code=true`, "has no base to diff"; a tag push gives `code=true`, "not a branch update" (the old script's tag rule); a failed run lookup gives `code=true`. A push of docs-only commit fa52fcfa onto its parent 8923791b, whose push run passed (real lookup), gives `code=false`; the current head runs everything because its parent has no passing push run.
- Aggregate: success passes; skipped passes only when `skippable` is `*`; failure, cancelled, no jobs and a failed `changes` fail.
- `test-table.sh` and shellcheck pass; `workflow-lint` default and strict report nothing; `gh actions-lock --verify-local --fail-on-warning` and `--verify` pass. Hosted CI result is on this PR's checks.
- Names unchanged: jobs `changes` and `linux-evidence`, workflow `ci`. `main` has no branch protection and no rulesets, and no workflow uses `workflow_run`.

## Decisions

- The ci-filter pin is the lock-verified tag `release-ae5fd61a0425ddd345f3145f86882a5a5496db67`, not a bare SHA with a comment: this workflow is onboarded to `actions.lock`, and `gh actions-lock` rewrites a bare SHA to that tag and fails `--verify-local` on one. The lock records the tag as commit ae5fd61a0425ddd345f3145f86882a5a5496db67.
- `aggregate.sh` was not named in the request. I replaced it because its only tests lived in the deleted `test-changes.sh`, and `mode: aggregate` does the same job.
- Only the filtered push to `main` path (real run lookup) is not exercised by this PR's CI; I ran it locally as above.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
