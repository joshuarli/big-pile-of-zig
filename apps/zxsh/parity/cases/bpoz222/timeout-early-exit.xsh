let h = spawn run --timeout=10s /bin/sh -c "exit 7" ?
let status = wait h?
print (status.exit_code()?)
