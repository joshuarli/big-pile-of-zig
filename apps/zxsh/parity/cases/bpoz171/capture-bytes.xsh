let c = run.capture --bytes sh -c "printf o; printf er >&2"
print "${c.stdout.len()} ${c.stderr.len()} ${c.status.ok}"
