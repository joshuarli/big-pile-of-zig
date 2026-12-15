proc f(n: Int) -> Result[UInt] {
  let u = n as UInt
  let w: UInt = u + 1 as UInt
  Ok(w)
}
match f(4) { Ok(v) => print "ok ${v}"; Err(e) => print "err ${e.message}" }
match f(-4) { Ok(v) => print "ok ${v}"; Err(e) => print "err ${e.message}" }
let big = 9223372036854775807
print (big as UInt)
let z = 0
print (z as UInt)
let s = "17"
print (s as UInt)
print "done"
