set -u
export TMPDIR="$PWD/.work/tmp" ZXSH_PARITY_FIXTURE_CONTAINER=bpoz-linux-fixtures XSH_REPO="$HOME/repos/laputa-systems/xsh"
bl=$(cd ../laputa-systems/buildlib && pwd) || exit 1
export PATH="$bl/.venv/bin:$PATH"
head=$(git rev-parse HEAD)
for n in 1 2; do
  log="$TMPDIR/parity67-$n.log"
  if [ "$(git rev-parse HEAD)" != "$head" ] || [ -n "$(git status --porcelain)" ]; then
    echo "run $n: checkout changed, stopping"; exit 1
  fi
  echo "run $n start $(date -u +%H:%M:%S) head $head load $(cut -d' ' -f1-3 /proc/loadavg)"
  ./zig build zxsh-parity -Dtarget=x86_64-linux-musl -Doptimize=ReleaseSafe -Dzxsh-buildlib="$bl" -j3 --summary all >"$log" 2>&1
  code=$?
  echo "run $n exit $code end $(date -u +%H:%M:%S) load $(cut -d' ' -f1-3 /proc/loadavg)"
  rg 'ratchet: |controls produced|of 5945|17166 tests in|passed, 30 skipped|Build Summary|^FAIL|receipt|error:' "$log" | cut -c1-320 | tail -40
  rg -q 'ratchet: [0-9]+ ids in the baseline, 0 lost' "$log" || { echo "run $n: no zero-loss native result, stopping"; exit 1; }
done
echo "both runs finished"
