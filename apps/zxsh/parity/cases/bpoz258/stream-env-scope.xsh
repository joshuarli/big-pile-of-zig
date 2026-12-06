# Origin: BPOZ-258, XSH 2c92eebef src/runtime/eval/stream.rs:160-235 and tests/xsh/resource-ownership.xsh:237-252: an env scope in a producer applies only while the producer runs, is undone across each suspension, and is released when a bounded consumer stops the producer.
error Plain = Bad(message: Str)
stream inner() [env, error] -> Stream[Str] {
  env ({XSH_PROBE_SCOPE: "inner"}) {
    yield env.get_or("XSH_PROBE_SCOPE", "none")?
    env ({XSH_PROBE_NESTED: "nested"}) {
      let scope = env.get_or("XSH_PROBE_SCOPE", "none")?
      let nested = env.get_or("XSH_PROBE_NESTED", "none")?
      yield f"{scope}/{nested}"
    }?
    yield env.get_or("XSH_PROBE_NESTED", "none")?
  }?
  yield env.get_or("XSH_PROBE_SCOPE", "none")?
}
stream failing() [error] -> Stream[Int] {
  yield 1
  Err(Plain.Bad(message: "plain"))?
}
stream wrapped() [env, error] -> Stream[Int] {
  env ({XSH_PROBE_SCOPE: "wrapped"}) { yield @failing() }?
}
for v in inner() {
  let outside = env.get_or("XSH_PROBE_SCOPE", "none")?
  let nested = env.get_or("XSH_PROBE_NESTED", "none")?
  print f"{v} {outside} {nested}"
}
let firsts = inner() |> take(1)
print f"{firsts[0]} {env.get_or("XSH_PROBE_SCOPE", "none")?}"
let caught = try { wrapped() |> collect() }
print (caught is Err(_))
print (env.get_or("XSH_PROBE_SCOPE", "none")?)
