proc choose(value = if true { return Err("failed") } else { 4 }) -> Result[Str, Str] { Ok("body") }
let captured = try { choose()? }
print ${captured ?? "recovered"}
