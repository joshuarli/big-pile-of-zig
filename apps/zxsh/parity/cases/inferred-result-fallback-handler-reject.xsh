pure handled(value, backup) { value ?? { |error| backup } }
pure relay(value, backup) { handled(value, backup) }
pure item(value) { value ?? { . } }
let failure: Result[Int, Str] = Err("failure")
print relay(failure, "wrong")
print item(failure)
