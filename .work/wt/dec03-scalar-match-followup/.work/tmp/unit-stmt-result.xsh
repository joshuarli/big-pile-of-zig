proc bound(x: Int) -> Result[Unit] { match x { 0 => Ok() } }
assert bound(0) is Ok(_)
assert bound(1) is Ok(_)
