let h = spawn run --accept=[7] /bin/sh -c "exit 7" ?
let status = wait h?
print (status.shell_code()?)
