let present = p"/sys/class".strip_prefix(p"/sys")?
print ${present.display()}
let missing = p"/sys".strip_prefix(p"/not-sys")?
print ${missing.display()}
