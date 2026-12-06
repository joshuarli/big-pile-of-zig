var max = 1
max = 0
let h = spawn run --cpumax=max /bin/echo should-not-launch ?
let _ = wait h?
