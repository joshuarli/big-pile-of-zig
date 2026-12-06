# Origin: Z4 gate review finding 1 (BPOZ-278), checked against Rust XSH 2c92eebef:
# a Result[Unit] export called through a module contract binding.
use svc
type Svc = module {
  export proc settle(v: Int) [error] -> Result[Unit, Error]
}
let api: Svc = svc
let r = api.settle(1)?
print "done"
