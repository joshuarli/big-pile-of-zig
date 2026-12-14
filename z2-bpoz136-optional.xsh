pure unit() -> Unit {}
pure maybe(flag: Bool) { if flag { unit() } else { null } }
let _ = maybe(true)
