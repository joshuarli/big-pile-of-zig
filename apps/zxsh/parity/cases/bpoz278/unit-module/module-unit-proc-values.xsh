# Origin: Z4 gate review finding 1 (BPOZ-278), checked against Rust XSH 2c92eebef:
# module exports returning Unit, Result[Unit] and an [io] Unit, called
# as Proc values and unwrapped.
use svc
let idle: Proc = svc.idle
print (idle.call(1)? is Unit)
let settle: Proc = svc.settle
print (settle.call(1)? is Unit)
let say: Proc = svc.say
print (say.call(1)? is Unit)
