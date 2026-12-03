error Trouble = Missing(tool: Str) | Failed(code: Int, stage: Str)

proc missing() -> Result[Str, Trouble] {
  Err(Trouble.Missing("tool"))
}

proc failed() -> Result[Str, Trouble] {
  Err(Trouble.Failed(7, "build"))
}

let first = match missing() {
  Err(Trouble.Missing{tool}) => tool
  else => "wrong"
}
let second = match failed() {
  Err(Trouble.Failed{code, stage}) => f"{code}:{stage}"
  else => "wrong"
}
let fallback = match failed() {
  Err(Trouble.Missing{tool}) => tool
  else => "other variant"
}
print $first
print $second
print $fallback
