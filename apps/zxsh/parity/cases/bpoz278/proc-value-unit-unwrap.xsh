# Origin: Z4 gate review finding 1 (BPOZ-278), checked against Rust XSH 2c92eebef:
# unwrapping the result of a Proc value that wraps a Unit-returning proc
# yields Unit as Any; zxsh used to dereference a null success value.
proc hold(v: Int) [] { }
let c: Proc = hold
let r = c.call(1)?
print "done"
