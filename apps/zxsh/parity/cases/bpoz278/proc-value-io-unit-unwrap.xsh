# Origin: Z4 gate review finding 1 (BPOZ-278), checked against Rust XSH 2c92eebef:
# the same for an [io] proc that prints; the unwrapped value is Unit.
proc hold(v: Int) [io] { print "u" }
let c: Proc = hold
let r = c.call(1)?
print (r is Unit)
