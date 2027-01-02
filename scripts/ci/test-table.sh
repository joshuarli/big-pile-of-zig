#!/bin/sh
# Prove the real path table scripts/ci/changed-paths.txt: prose and tickets run nothing; source, the lockfile,
# workflows, the table itself and a path no rule names run everything.
#
#   CI_FILTER=PATH/TO/buildlib/ci-filter/run scripts/ci/test-table.sh
#
# CI_FILTER is buildlib's ci-filter entry, which runs on the same pinned XSH runtime as the action. The changes
# job takes it from the `entry` output of the action step that maps the changed paths. Outside CI a missing
# CI_FILTER skips the test, with a notice; in CI it fails.
set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)
table="$root/scripts/ci/changed-paths.txt"

if [ -z "${CI_FILTER:-}" ]; then
  if [ -n "${CI:-}" ]; then
    echo "test-table: CI_FILTER is not set" >&2
    exit 2
  fi
  echo "test-table: skipped; set CI_FILTER to buildlib's ci-filter/run to run it"
  exit 0
fi

failures=0
fail() {
  echo "test-table: $*" >&2
  failures=$((failures + 1))
}

# expect LABEL WANT PATH...: the code group the real table gives a change of exactly these paths.
expect() {
  label=$1
  want=$2
  shift 2
  got=$("$CI_FILTER" paths "$table" "$@") || { fail "$label: the filter failed"; return; }
  [ "$(printf '%s\n' "$got" | head -n 1)" = "code=$want" ] || fail "$label: want code=$want, got $got"
}

expect 'a ticket edit' false work/tickets/BPOZ-1.json
expect 'agent instructions and the readme' false AGENTS.md README.md CLAUDE.md
expect 'the roadmap' false docs/roadmap.md
expect 'every top-level document' false docs/architecture.md docs/bun-supplement.md docs/commands.md docs/consumer-export.md docs/lint.md docs/linux-qualification.md docs/provenance.md docs/qualification.md docs/testing.md docs/toolchain.md
expect 'several prose files' false work/tickets/BPOZ-1.json docs/roadmap.md README.md
expect 'no paths' false
expect 'a library source file' true libs/stdx/src/root.zig
expect 'a library readme' true libs/toml/README.md
expect 'an app readme' true apps/zxsh/README.md
expect 'a vendored readme' true vendor/sqlite3/README.md
expect 'a support document' true support/org/docs/AI.md
expect 'a nested document' false docs/evidence/run.md
expect 'a non-markdown file under docs' true docs/figure.svg
expect 'a test file' true tests/xsh-contract/registry.tsv
expect 'a gate script' true tests/gates/linux/check_record.xsh
expect 'a script' true scripts/verify.sh
expect 'the build file' true build.zig
expect 'the build manifest' true build.zig.zon
expect 'a build helper' true build/linux.zig
expect 'the compiler launcher' true zig
expect 'the compiler version pin' true .zig-version
expect 'the toolchain checksums' true toolchain/SHA256SUMS
expect 'the provenance record' true provenance.json
expect 'the repository inventory' true .repos-inventory.tsv
expect 'the Makefile' true Makefile
expect 'the ci workflow' true .github/workflows/ci.yml
expect 'another workflow' true .github/workflows/qualification-macos.yml
expect 'the action lock' true .github/workflows/actions.lock
expect 'the tool lock' true .github/tools.lock.json
expect 'the filter table' true scripts/ci/changed-paths.txt
expect 'the gitignore' true .gitignore
expect 'a path no rule names' true brand-new-file.xyz
expect 'prose with one source file' true work/tickets/BPOZ-1.json libs/stdx/src/root.zig
expect 'a path with a space' true 'tests/fixtures/sp ace/a b.bin'

[ "$failures" -eq 0 ] || exit 1
echo 'test-table: ok'
