let status = run xsh-definitely-missing-command | run sh -c "echo second"
print $status.kind
print ${status.segments.len()}
print ${status.segments[0].kind}
print ${status.segments[1].kind}
