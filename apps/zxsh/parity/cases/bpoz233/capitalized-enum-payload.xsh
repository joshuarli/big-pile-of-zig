enum E { A, B(Int) }
let e: E = A
match e {
  B => print "b"
  else => print "o"
}
