proc uint(text: Str) [error] -> Result[UInt] { Ok(text as UInt) }
let number: UInt = uint("42")?
assert number == 42
assert uint("-1") is Err(_)
assert uint("18446744073709551616") is Err(_)
print $number
