error E = Missing(file: Str) | Bad
let e: E = E.Missing(file: "x")
assert e is .Missing {file: name}
