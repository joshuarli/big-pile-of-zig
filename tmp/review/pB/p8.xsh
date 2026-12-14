let r: Result[Int, Str] = Ok(1)
print ${r is Ok(1)} ${r is Err(_)} ${r is Ok(_)}
