pure item(value) { value ?? { . } }
let input: Result[Int, Str] = Err("failure")
print item(input)
