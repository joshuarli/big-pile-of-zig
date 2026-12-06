# Origin: Z4 gate review finding 1 (BPOZ-278), checked against Rust XSH 2c92eebef:
# a Proc.call result of Unit through `??`.
proc hold(v: Int) [] { }
let c: Proc = hold
let r = c.call(1) ?? 5
print "done"
