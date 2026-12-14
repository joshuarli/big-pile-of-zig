enum Tok { A, B, C }

proc show(t: Tok) {
  t == A
  match t {
    A => print a
    B => print b
  }
}

show(A)
