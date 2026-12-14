fn f(r: Result[Str]) -> Str {
  return r?.trim()
}
print (f(env.get("NOPE_ZZ")))
