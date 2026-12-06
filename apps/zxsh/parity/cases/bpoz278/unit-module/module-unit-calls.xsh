# Origin: Z4 gate review finding 1 (BPOZ-278), checked against Rust XSH 2c92eebef:
# calls of Unit and Result[Unit] module exports, direct and through a
# module contract binding.
use svc
svc.idle(1)
let r = svc.settle(1)?
svc.say(1)
print "done"
