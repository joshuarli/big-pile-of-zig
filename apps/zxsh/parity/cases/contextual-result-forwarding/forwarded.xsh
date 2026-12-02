use wrappers as imported
proc wrap(value) { value }
let local: Result[Int, Str] = wrap(Err("local"))?
let other: Result[Int, Str] = imported.wrap(Err("imported"))?
let named: Result[Int, Str] = imported.wrap(value: Err("named"))?
assert local == Err("local")
assert Err("imported") == other
assert named == Err("named")
let retained: Result[Int, Str] = Err("retained")
let passed: Result[Int, Str] = imported.wrap(retained)?
assert passed == retained
match other { Ok(value) => { print $value }
  Err(payload) => { print $payload } }
