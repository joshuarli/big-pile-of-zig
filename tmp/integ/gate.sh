#!/bin/sh
cd /Users/josh/repos/big-pile-of-zig
L=.work/tmp/integ
run(){ n=$1; shift; "$@" > $L/$n.log 2>&1; echo "$n $?" >> $L/status; }
: > $L/status
run check ./zig build check
run lint ./zig build lint
run app sh -c 'cd apps/zxsh && ../../zig build test'
run z0 ./zig build gate-z0
run parity ./zig build zxsh-parity
