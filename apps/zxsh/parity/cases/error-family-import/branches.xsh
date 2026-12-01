use model as local
pure ok() -> Result[Int, local.Trouble] { Ok(7) }
proc branch(value: Result[Int, local.Trouble]) [io] -> Str {
  match value {
    Err(local.Trouble.Missing {reason}) => { print "failure"; reason }
    else => { print "success"; "fallback" }
  }
}
print ${branch(local.missing())}
print ${branch(ok())}
