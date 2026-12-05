let h = spawn run --accept=[0,0] /bin/echo should-not-launch ?
let _ = wait h?
