pure decode(value) -> Result[Str] { value[0..1] as Str }
let _ = decode("hello")
