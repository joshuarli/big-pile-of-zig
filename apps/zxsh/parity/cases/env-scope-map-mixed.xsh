proc keyed(name: Str, value: Int) [env, error] -> Result[Str] {
  env ({[name]: value, ["SCOPE_LITERAL"]: true}) { env.get(name)? }?
}

print ${keyed("SCOPE_KEY", 3)?}
