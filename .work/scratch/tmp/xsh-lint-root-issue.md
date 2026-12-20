## Summary

At `996fa61aea7dd20678438897d5693c569a9a5d81`, directory lint root selection can discard every diagnostic from a cyclic import component.

`select_lint_roots` reduces each otherwise unreachable weakly connected component to its lexicographically smallest member, without checking whether that member can reach the cycle (https://github.com/laputa-systems/xsh/blob/996fa61aea7dd20678438897d5693c569a9a5d81/crates/xsht/src/cli/lint.rs#L1337-L1363). With an empty `a.xsh`, a `y.xsh`/`z.xsh` cycle, and `z.xsh` importing `a.xsh`, directory lint chooses `a.xsh` as the only root. It exits zero and reports three clean files; linting `y.xsh` explicitly reports `parse.module-cycle`.

## Environment

- Alpine Linux edge, x86_64, Linux 7.2.9-2-stable
- Reproducer below uses the pinned static musl `xsht` release asset for `702157aa0d86d7d4a03cbfa89cd9f373fd450cc4`, SHA-256 `5812a0c576502ad809b95a975445c20251c9ca984b47d2a0a94c38ff569663f9`
- Also reproduced with a local debug `cargo build -p xsht --bin xsht` at tip `996fa61aea7dd20678438897d5693c569a9a5d81`; the selection algorithm is unchanged there

## Reproduction

```sh
set -eu
asset=https://github.com/laputa-systems/xsh/releases/download/release-702157aa0d86d7d4a03cbfa89cd9f373fd450cc4/xsht-release-702157aa0d86d7d4a03cbfa89cd9f373fd450cc4-x86_64-linux-musl
curl -fL -o xsht "$asset"
echo '5812a0c576502ad809b95a975445c20251c9ca984b47d2a0a94c38ff569663f9  xsht' | sha256sum -c
chmod +x xsht
mkdir case
: > case/a.xsh
printf 'use z\nlet lint_y = 1\nprint $lint_y\n' > case/y.xsh
printf 'use y\nuse a\nlet lint_z = 1\nprint $lint_z\n' > case/z.xsh
cat > Dockerfile <<'DOCKER'
FROM scratch
COPY xsht /xsht
COPY case /case
ENTRYPOINT ["/xsht"]
DOCKER
docker build --no-cache -q -t xsh-lint-root-repro . >/dev/null
set +e
docker run --rm xsh-lint-root-repro lint /case >directory.out 2>&1
status=$?
set -e
cat directory.out
test "$status" -eq 2
grep -q 'parse.module-cycle' directory.out
```

The final assertions describe the expected behavior, so the script currently fails after printing:

```text
xsht lint: 3 files in 0.01s (thread time by stage: discover 0.00s, load 0.00s, check 0.00s, lint 0.00s)
```

Control against the same image:

```sh
docker run --rm xsh-lint-root-repro lint /case/y.xsh
```

exits 2 and prints:

```text
err[parse.module-cycle]: cyclic module import
  /case/z.xsh:1:1
  use y
  ^^^^^ module import cycle starts here
xsht lint: 1 file in 0.00s (thread time by stage: discover 0.00s, load 0.00s)
```

## Expected

Directory lint selects at least one root per source strongly connected component of the candidate import graph, so every candidate file is in some root's outgoing reachability closure. In this fixture it exits 2 and reports the module cycle exactly once.

## Actual

Directory lint exits 0, reports `xsht lint: 3 files`, and emits no diagnostic.
