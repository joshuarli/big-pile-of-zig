let h = spawn run --cpumax=1 /bin/echo hi ?
let _ = wait h?
