pure select(value) { value ?? Ok(7) }
let good: Result[Str, Str] = Ok("text")
let source: Result[Str, Str]? = good
let _ = select(source)
