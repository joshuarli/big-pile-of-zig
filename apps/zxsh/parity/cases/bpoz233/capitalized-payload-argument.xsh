enum E { A, B(Int) }
let e: E = B(1)
match e {
  B(Foo) => print "b"
  else => print "o"
}
