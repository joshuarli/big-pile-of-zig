let marker = "capture:"
pure attach(value) { {marker: marker, value: value} }
let operation = attach
pure factory() { operation }
let make = factory()
let integer = make(42)
let text = make("demo")
assert integer.marker == "capture:"
assert integer.value == 42
assert text.marker == "capture:"
assert text.value == "demo"
print f"{integer.marker}{integer.value}"
print f"{text.marker}{text.value}"
