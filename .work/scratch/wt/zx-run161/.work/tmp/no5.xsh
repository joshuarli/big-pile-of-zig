let status = run false | run xsh-definitely-missing-command
print $status.kind
print ${status.segments.len()}
assert status.segments[0].kind == "exit"
