var codes = [7]
let h = spawn run.status --accept=codes /bin/sh -c "exit 7" ?
codes = [0]
let status = wait h?
print (status.exit_code()?)
