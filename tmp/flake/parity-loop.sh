#!/bin/sh
# usage: parity-loop.sh CANDIDATE REFERENCE CASE N PAR OUTDIR
cand=$1 ref=$2 case=$3 n=$4 par=$5 out=$6
rm -rf "$out"; mkdir -p "$out"
seq 1 "$n" | xargs -P "$par" -I{} sh -c '
python3 -I ./scripts/zxsh-parity.py --candidate "$1" --reference "$2" --case "$3" >"$4/run-$5.log" 2>&1
echo $? >"$4/run-$5.status"
' sh "$cand" "$ref" "$case" "$out" {}
