use identity as models
let transform = models.identity
let integer = transform(42)
let text = transform(value: "demo")
let boolean = transform(false)
assert integer == 42
assert text == "demo"
assert !boolean
print $integer
print $text
print $boolean
