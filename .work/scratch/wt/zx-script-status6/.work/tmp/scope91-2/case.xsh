let count = env ({A: "1"}) { "4".parse_int() }?
let text = count.str()
print ${text}
