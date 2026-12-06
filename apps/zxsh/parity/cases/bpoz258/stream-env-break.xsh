# Origin: BPOZ-258, XSH 2c92eebef src/runtime/eval/stream.rs: a consumer that stops a producer suspended inside an env scope leaves the caller's environment unchanged.
stream inner() [env, error] -> Stream[Str] {
  env ({XSH_PROBE_SCOPE: "inner"}) {
    yield "a"
    yield "b"
  }?
}
for v in inner() {
  print $v
  break
}
print (env.get_or("XSH_PROBE_SCOPE", "none")?)
let s = inner()
for v in s {
  print $v
  break
}
print (env.get_or("XSH_PROBE_SCOPE", "none")?)
proc later() [env, error] -> Str {
  let held = inner()
  for v in held { break }
  env.get_or("XSH_PROBE_SCOPE", "none")?
}
print later()
print (env.get_or("XSH_PROBE_SCOPE", "none")?)
