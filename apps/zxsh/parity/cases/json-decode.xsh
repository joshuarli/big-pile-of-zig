pure load(s: Str) -> Result[Any] { json.decode(s: s) }
let document = load("{\n\"item\": [42, true, null],\n\"name\": \"demo\"\n}")?
let answer = json.get(document, ["item", 0])?
assert answer.require(Int)? == 42
let absent = json.get(document, ["item", 2])?
assert absent == null
let name = json.get(document, ["name"])?
assert name.require(Str)? == "demo"
let scalar = json.decode("42")?
assert scalar.require(Int)? == 42
let blank = json.decode(" ")
if let Err(failure) = blank { print $failure.message } else { assert false }
let duplicate = json.decode("{\"item\":1,\"item\":2}")
if let Err(failure) = duplicate { print $failure.message } else { assert false }
let trailing = json.decode("1 2")
if let Err(failure) = trailing { print $failure.message } else { assert false }
let integer_overflow = json.decode("9223372036854775808")
if let Err(failure) = integer_overflow { print $failure.message } else { assert false }
let float_overflow = json.decode("1e400")
if let Err(failure) = float_overflow { print $failure.message } else { assert false }
