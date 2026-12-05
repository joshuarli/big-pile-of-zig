let codes = [7]
let h = spawn run --accept=(codes) /bin/sh -c "exit 7" ?
let status = wait h?
print (status.exit_code()?)
