let dirs = [p"/bin", p"/usr/bin", p"/sbin", p"/usr/sbin"]
let h = spawn run PATH=(dirs) echo selected ?
let _ = wait h?
