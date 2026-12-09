let h = spawn run --timeout=1 /bin/echo should-not-launch ?
let _ = wait h?
