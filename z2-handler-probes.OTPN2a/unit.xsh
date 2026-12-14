pure handled(value) { value ?? { |error| let _ = error } }
let input: Result[Unit, Str] = Err("failure")
let _ = handled(input)
