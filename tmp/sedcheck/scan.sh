#!/bin/sh
# usage: scan.sh TOOL OUTDIR FILE
tool="$1"; out="$2"; f="$3"
name=$(printf '%s' "$f" | tr '/' '_')
"$tool" check "$f" > "$out/$name.out" 2>&1
echo "$? $f" > "$out/$name.status"
