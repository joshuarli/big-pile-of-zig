pure identity(value) { value }
pure ignore(value) -> Unit { let _ = value }
pure apply(callback, value) { callback(value) }
let integer = apply(identity, 42)
let text = apply(identity, "demo")
assert integer == 42
assert text == "demo"
apply(ignore, integer)
apply(ignore, text)
print $integer
print $text
