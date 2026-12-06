error E = Missing(file: Str) | Bad
let e: E = E.Missing(file: "x")
print "${e is .Missing {nope: 1}}"
