let s = run.status --accept=[0, 3] sh -c "exit 3"
print "${s.ok} ${s.exited_with(3)} ${s.exit_code()?}"
