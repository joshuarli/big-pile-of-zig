pure fallback(value) { value ?? 17 }
let good: Result[Int, Str] = Ok(5)
let bad: Result[Int, Str] = Err("kept")
assert fallback(good) == 5
assert fallback(bad) == 17
assert (good ?? 0) == 5
assert (bad ?? 9) == 9
print ${fallback(bad)}
