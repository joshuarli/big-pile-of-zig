use model as local
let failure: Result[Int, local.Trouble] = local.missing()
pure message() -> Str {
  match failure { Err(local.Trouble.Missing {reason}) => reason; else => "unexpected" }
}
print ${message()}
