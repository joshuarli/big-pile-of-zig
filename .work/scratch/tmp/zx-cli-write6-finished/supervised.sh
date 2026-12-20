#!/bin/sh
set -eu
runner=$1
shift
cd .work/tmp/gatefixture
flock "$SLOT" docker exec --user 1000:1000 --workdir "$PWD" --env HOME=/home/compat --env "TMPDIR=$TMPDIR" --env LC_ALL=C bpoz-linux-fixtures flock "$TMPDIR/paired-supervisor.lock" env "$@" "$runner" test -j 1 --exact-id dev/tests/test-gates.xsh::test_gate_cancel_consumes_owned_descendants_before_exit_130 --exact-id dev/tests/test-gates.xsh::test_native_gate_reports_required_skips_as_incomplete --exact-id dev/tests/test-gates.xsh::test_bounded_gate_timeout_consumes_leader_and_descendant_cleanup
