let s: Str? = null
let v = if let x = s { x.replace("a", with: "b") } else { null }
assert v == null
