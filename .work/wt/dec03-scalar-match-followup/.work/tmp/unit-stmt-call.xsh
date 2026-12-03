proc nop() [] -> Unit {}
proc bound(x: Int) -> Result[Unit] { match x { 0 => nop() } }
assert bound(1) is Ok(_)
