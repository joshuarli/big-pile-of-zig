proc nop() [] -> Unit {}
proc bound(x: Int) -> Result[Unit] { match x { 0 => Ok(), else => nop() } }
assert bound(1) is Ok(_)
