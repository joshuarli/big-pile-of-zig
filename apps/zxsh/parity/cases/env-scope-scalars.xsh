proc show(value) [env, error] -> Result[Str] {
  env ({SCOPE_SCALAR: value}) { env.get("SCOPE_SCALAR")? }?
}

proc keyed(name: Str, value: Int) [env, error] -> Result[Str] {
  env ({[name]: value, ["SCOPE_LITERAL"]: value + 1}) { env.get(name)? + "/" + env.get("SCOPE_LITERAL")? }?
}

print ${show(-7)?}
print ${show(0)?}
print ${show(2KiB)?}
print ${show(false)?}
print ${show(90s)?}
print ${show(1500ms)?}
print ${show(p"/p")?}
let listed: List[Path] = [p"/x", p"/y"]
print ${show(listed)?}
print ${keyed("SCOPE_KEY", 3)?}
let fixed = env ({SCOPE_INT: 42, SCOPE_BOOL: true, SCOPE_DURATION: 2m}) {
  env.get("SCOPE_INT")? + " " + env.get("SCOPE_BOOL")? + " " + env.get("SCOPE_DURATION")?
}?
print $fixed
print ${env.get_or("SCOPE_SCALAR", "unset")?}
