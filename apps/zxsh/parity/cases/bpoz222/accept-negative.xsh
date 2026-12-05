let h = spawn run --accept=[-1] /bin/echo should-not-launch ?
let _ = wait h?
