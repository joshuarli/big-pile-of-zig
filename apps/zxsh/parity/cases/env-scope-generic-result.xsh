proc scoped(value) [env, error] -> Result[Str] {
  env ({SCOPE_RESULT: value}) { env.get("SCOPE_RESULT")? }?
}

let value: Result[Str, Str] = Ok("data")
print ${scoped(value)?}
