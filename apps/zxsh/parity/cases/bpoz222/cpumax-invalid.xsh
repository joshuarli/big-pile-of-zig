let h = spawn run --cpumax=0 /bin/echo should-not-launch ?
let _ = wait h?
