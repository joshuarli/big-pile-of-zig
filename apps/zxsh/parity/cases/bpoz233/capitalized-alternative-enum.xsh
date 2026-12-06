enum E { A, B, C }
let e: E = A
match e {
  B => print "b"
  A | Foo => print "a"
}
