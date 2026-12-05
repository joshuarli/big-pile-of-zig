proc preload(value) [env, error] -> Result[Str, Error] {
  if value == null { "absent" } else {
    env ({SCOPE_TAIL: value}) { env.get("SCOPE_TAIL")? }?
  }
}

print ${preload(1.5)?}
