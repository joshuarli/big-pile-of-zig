# Origin: BPOZ-255, XSH 2c92eebef: only an undeclared return infers the
# assertion's Result; a declared Unit, a non-tail assertion and a ? tail
# propagate and need the error effect.
proc not_tail(r: Result[Int]) [] {
  test.error_kind(r, "parse-int")
  print "x"
}

proc declared_unit(r: Result[Int]) [io] -> Unit {
  test.error_kind(r, "parse-int")
}

proc propagated(r: Result[Int]) [io] {
  test.error_kind(r, "parse-int")?
}

test test_unused { |ctx|
  assert true
}
