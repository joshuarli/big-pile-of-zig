let s = run.status sh -c "echo e >&2; exit 1" 2> err.txt
run sh -c "echo f >&2" 2>> err.txt
let e = run.text cat err.txt
print "${s.ok} ${s.exited_with(1)} [${e}]"
