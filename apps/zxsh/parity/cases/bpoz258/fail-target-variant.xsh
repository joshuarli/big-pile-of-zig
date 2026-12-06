# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:54: `fail .Variant(...)` selects the variant from the declared typed Result family.
error E = A | B(n: Int)
proc f(k: Int) [error] -> Result[Int, E] {
  if k == 0 { fail .B(n: 4) }
  if k == 1 { fail .A() }
  k
}
match f(0) {
  Ok(v) => print $v
  Err(e) => match e {
    E.B {n} => print $n
    E.A => print "a"
  }
}
print (f(1) is Err(E.A))
print (f(2) is Ok(2))
