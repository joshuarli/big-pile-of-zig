proc choose(value = if true { return "owned" } else { 4 }) -> Result[Str] { Ok("body") }
print ${choose()?}
