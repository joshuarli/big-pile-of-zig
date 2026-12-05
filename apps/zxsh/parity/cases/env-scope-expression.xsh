proc read() [env, error] -> Result[Str] {
  env.get_or("SCOPE_EXPR", "outer")
}

proc tail(value: Str) [env, error] -> Result[Str] {
  env ({SCOPE_EXPR: value}) { read()? + "!" }?
}

proc observe(value: Str) [env, error, io] -> Result[List[Str]] {
  var deferred = ""
  let inside = env ({SCOPE_EXPR: value}) {
    defer { deferred = read()? }
    read()?
  }?
  [inside, deferred, read()?]
}

proc nested() [env, error] -> Result[Str] {
  let outer = env ({SCOPE_EXPR: "a"}) {
    let inner = env ({SCOPE_EXPR: "b"}) { read()? }?
    inner + read()?
  }?
  outer + read()?
}

print ${tail("t")?}
print ${observe("o")?.join(",")}
print ${nested()?}
let seven = env ({SCOPE_EXPR: "x"}) { 7 }?
print $seven
let failed: Result[Int] = try {
  let bad = env ({SCOPE_EXPR: [p"/a:b"]}) { 1 }?
  bad + 1
}
match failed {
  Ok(_) => print "ok"
  Err(error) => print $error.message
}
print ${read()?}
