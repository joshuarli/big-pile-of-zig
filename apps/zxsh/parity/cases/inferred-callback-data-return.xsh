pure named(payload: Int, scale: Int = 2) -> Int {
  payload * scale
}
pure keep(f, x) {
  let _ = f(x)
  f
}
let returned = keep(f: named, x: 3)
let reversed = keep(x: 4, f: named)
let alias = returned
let explicit_order = returned(payload: 5, scale: 3)
let reversed_order = alias(scale: 4, payload: 6)
let omitted_default = reversed(payload: 7)
assert explicit_order == 15
assert reversed_order == 24
assert omitted_default == 14
print f"{explicit_order} {reversed_order} {omitted_default}"
