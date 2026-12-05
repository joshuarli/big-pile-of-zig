let s = run.status sh -c "exit 3"
print "${s.ok} ${s.exited()} ${s.signaled()} ${s.exited_with(3)} ${s.exited_with(0)} ${s.exit_code()?}"
