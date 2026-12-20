let status = run xsh-definitely-missing-command | run sh -c "echo second"
print $status.kind
print ${status.segments.len()}
