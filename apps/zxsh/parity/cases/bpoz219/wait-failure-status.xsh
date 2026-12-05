let child = spawn run sh -c "exit 7" ?
let status = wait child?
assert !status.ok
assert status.exited_with(7)
print ${status.shell_code()?}
