let base = {a: {b: 1, c: 2}}
let after = {...base, a.b: 3}
print $after.a.b
