proc choose(value = if true { return Ok("owned") } else { 4 }) -> Result[Str] { Ok("body") }
print ${choose()?}
