let h = spawn run --accept="zero" /bin/echo should-not-launch ?
let _ = wait h?
