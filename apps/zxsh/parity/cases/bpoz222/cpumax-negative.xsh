let h = spawn run --cpumax=-1 echo should-not-launch ?
let _ = wait h?
