error E = A
let a: Error = E.A("bad")
proc unwrap(x: Error) [error] -> Result[Int] { Err(x) }
if let Err(b) = unwrap(a) { assert a == b } else { assert false }
