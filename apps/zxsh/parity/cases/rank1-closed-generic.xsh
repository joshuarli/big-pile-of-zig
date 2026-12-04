type StringIdentity = pure(value: Str) -> Str
type NumberIdentity = pure(value: Int) -> Int
pure identity(value) { value }
let shared = identity
let text: StringIdentity = shared
let number: NumberIdentity = identity
assert text("row") == "row"
assert number(7) == 7
print "closed generic values preserved"
