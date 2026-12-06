type F = {a: Int}
proc o(name: Str) [env, error] -> Result[F, Error] {
  let v = env.get(name)?.parse_int()?
  {a: v}
}
proc a(name: Str) [env, error] {
  let x = o(name) ?? { |e|
    print f"absent {e.message}"
    return
  }
  print $x.a
}
a("HOME_NOPE")
a("SHLVL")
proc b() [env, error] -> Result[Int, Error] {
  let y = o("NOPE_X") ?? { |_| fail "no" }
  Ok(y.a)
}
print (b() is Err(_))
