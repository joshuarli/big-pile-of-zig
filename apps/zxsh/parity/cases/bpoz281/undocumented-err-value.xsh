p"m.xsh".write("export pure f() -> Int { 1 }\n")
let loaded = module.load(p"m.xsh")
print ${loaded is Err(_)}
match loaded {
  Ok(_) => print "ok"
  Err(e) => print ${e.message}
}
