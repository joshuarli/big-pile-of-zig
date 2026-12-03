proc failing() -> Result[Str, Str] { Err("failed") }
proc choose(value = if true { return failing()? } else { 4 }) -> Result[Str, Str] { Ok("body") }
let captured = try { choose()? }
print ${captured ?? "recovered"}
