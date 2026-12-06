let dirs = [p"/bin:invalid", p"/usr/bin"]
let h = spawn run PATH=(dirs) echo should-not-launch ?
let _ = wait h?
