var codes = [0]
codes = [256]
let h = spawn run --accept=codes /bin/echo should-not-launch ?
let _ = wait h?
