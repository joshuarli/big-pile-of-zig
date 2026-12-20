pure f(value: Str) -> Int { value as Int }
proc g() -> Result[Int, Str] { Ok(f("bad")) }
print ${g() is Err(_)}
