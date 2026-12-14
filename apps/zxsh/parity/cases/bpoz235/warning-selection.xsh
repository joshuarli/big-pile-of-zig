enum Tok { A, B }
proc show(t: Tok) {
  match t {
    A => print a
    B => print b
    A => print again
  }
}
show(A)
