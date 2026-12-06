let child = spawn run.status sh -c "exit 7" ?
let status = wait child?
print ${status.shell_code()?}
