enum E { A, B(Int), C }
let e: E = A
match e {
  C => print "c"
  A | B => print "a"
}
