let captured = run.capture --bytes /bin/sh -c "/bin/dd if=/dev/zero bs=65536 count=8 2>/dev/null & /bin/dd if=/dev/zero bs=65536 count=8 >&2 2>/dev/null & wait"
print (captured.stdout.len()) (captured.stderr.len())
