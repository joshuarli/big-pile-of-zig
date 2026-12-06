# Origin: Z4 gate review finding 1 (BPOZ-278), checked against Rust XSH 2c92eebef:
# a Proc.call result of Unit through if let.
proc hold(v: Int) [] { }
let c: Proc = hold
if let Ok(v) = c.call(1) {
  print "ok"
}
