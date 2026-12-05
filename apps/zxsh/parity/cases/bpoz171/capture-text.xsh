let c = run.capture --text sh -c "echo out; echo err >&2; exit 2"
print "[${c.stdout}][${c.stderr}] ${c.status.ok} ${c.status.exited_with(2)}"
