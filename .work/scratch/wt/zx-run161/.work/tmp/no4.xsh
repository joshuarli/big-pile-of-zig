let status = run sleep 2 | run xsh-definitely-missing-command | run true
print $status.kind
print ${status.segments.len()}
