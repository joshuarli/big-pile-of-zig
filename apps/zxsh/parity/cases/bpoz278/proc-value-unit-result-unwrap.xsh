# Origin: Z4 gate review finding 1 (BPOZ-278), checked against Rust XSH 2c92eebef:
# the same for a proc returning Result[Unit].
proc hold(v: Int) [error] -> Result[Unit] { Ok() }
let c: Proc = hold
let r = c.call(1)?
print "done"
