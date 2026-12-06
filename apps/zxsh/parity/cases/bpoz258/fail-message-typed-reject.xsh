# Origin: BPOZ-258, XSH 2c92eebef: a message `fail` in a typed Result callable is a type mismatch, not a variant.
error E = A | B(n: Int)
proc f() [error] -> Result[Int, E] { fail "x" }
