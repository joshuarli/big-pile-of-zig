error E = Missing(file: Str) | Bad
error Other = Gone
let e: E = E.Missing(file: "x")
print "${e is .Gone {..}}"
