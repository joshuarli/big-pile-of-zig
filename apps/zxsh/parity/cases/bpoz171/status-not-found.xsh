let s = run.status bpoz171-no-such-program
print "${s.ok} ${s.exited()} ${s.signaled()} ${s.exited_with(127)} ${s.exited_with(0)}"
