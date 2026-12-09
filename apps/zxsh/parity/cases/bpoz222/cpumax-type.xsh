let h = spawn run --cpumax=1s echo should-not-launch ?
let _ = wait h?
