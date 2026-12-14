pure handled(value, backup) { value ?? { |error| backup } }
pure relay(value, backup) { handled(value, backup) }
let input: Result[Int, Str] = Err("failure")
print relay(input, "wrong")
