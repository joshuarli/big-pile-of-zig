#!/bin/sh
set -eu
rm -f limited-new
trap "" XFSZ
ulimit -f 0
exec "$1" write-probe.xsh
