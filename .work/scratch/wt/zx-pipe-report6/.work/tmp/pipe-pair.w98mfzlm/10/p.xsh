let captured = run.capture --text sh -c "exit 3" | run cat
assert captured.status.exited_with(3)
