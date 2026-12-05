pure unit() -> Unit {}
pure echo(value: Unit) -> Unit { value }
pure changed() -> Unit {
  var v = [1]
  v[0] = 2
}
let first = unit()
let second = echo(first)
let eq = first == second
let ne = changed() != unit()
print $eq $ne
assert echo(unit()) == changed()
assert unit() != echo(second)
