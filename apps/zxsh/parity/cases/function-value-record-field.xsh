pure identity(value) { value }
let f = identity
print f(1) f("a")
let r = {copy: identity}
print r.copy(2) r.copy("b")
