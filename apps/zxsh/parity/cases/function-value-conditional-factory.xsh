pure identity(value) { value }
proc factory(flag) {
  if flag { return identity }
  return identity
}
let operation = factory(true)?
let integer: Int = operation(42)
let text: Str = operation("demo")
assert integer == 42
assert text == "demo"
print $integer
print $text
