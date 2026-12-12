proc f(target: Path) {
  target.write(b"x", 0o644)
  print "f after"
}
proc g(target: Path) {
  f(target)
  print "g after"
}
proc ff(target: Path) [fs, error, io] {
  target.write(b"x", 0o644)
  print "ff after"
}
let missing = p"no/such/file"
let a = try { f(missing) }
if let Err(_) = a { print "a err" } else { print "a ok" }
let b = try { g(missing) }
if let Err(_) = b { print "b err" } else { print "b ok" }
let c = try { ff(missing) }
if let Err(_) = c { print "c err" } else { print "c ok" }
let d: Result[Unit] = try { g(missing) }
if let Err(_) = d { print "d err" } else { print "d ok" }
let e: Result[Unit] = g(missing)
if let Err(_) = e { print "e err" } else { print "e ok" }
let written = try { g(p"zz") }
if let Err(_) = written { print "written err" } else { print "written ok" }
print "end"
