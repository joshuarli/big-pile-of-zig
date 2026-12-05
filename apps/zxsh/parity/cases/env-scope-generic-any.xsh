proc scoped(value) [env, error] -> Result[Str] {
  env ({SCOPE_ANY: value}) { env.get("SCOPE_ANY")? }?
}

let value: Any = "opaque"
print ${scoped(value)?}
