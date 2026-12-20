let output = run.text cat <& 0
let sent = run.text printf "switched" >&2
assert sent == ""
let status = run.status sh -c "echo err; exit 7" >&2
assert status.exited_with(7)
print $output
