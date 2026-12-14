#!/bin/sh
# usage: stress.sh BIN CASE N PAR OUTDIR
bin=$1 case=$2 n=$3 par=$4 out=$5
rm -rf "$out"; mkdir -p "$out"
seq 1 "$n" | xargs -P "$par" -I{} sh -c '
d="$1/run-$2"; mkdir -p "$d"; cd "$d" || exit 1
"$3" "$4" >stdout 2>stderr; echo $? >status
' sh "$out" {} "$bin" "$case"
