error Trouble = Missing(reason: Str)
pure ok() -> Result[Int, Trouble] { Ok(7) }
let success = ok()
pure message() -> Str {
  match success { Err(Trouble.Missing {reason}) => reason; else => "fallback" }
}
print ${message()}
