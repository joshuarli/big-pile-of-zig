# Origin: Z4 gate review finding 1 (BPOZ-278), checked against Rust XSH 2c92eebef:
# a Proc.call result of Unit tested with is and matched.
proc hold(v: Int) [] { }
let c: Proc = hold
let r = c.call(1)
print (r is Ok(_))
match r {
  Ok(v) => print "ok"
  Err(e) => print "err"
}
