let h = spawn run --accept=[] /bin/echo should-not-launch ?
let _ = wait h?
