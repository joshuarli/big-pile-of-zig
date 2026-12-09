let s = run.status sh -c "kill -9 $$"
print "${s.ok} ${s.exited()} ${s.signaled()} ${s.exited_with(9)} ${s.exited_with(137)}"
