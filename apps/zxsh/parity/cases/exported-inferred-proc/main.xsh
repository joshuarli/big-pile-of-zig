use operations
let wrap = operations.wrap
let report = operations.report
let number = wrap(42)?
let text = wrap(value: "demo")?
assert number == 42
assert text == "demo"
assert report(true)? == true
print $number
print $text
