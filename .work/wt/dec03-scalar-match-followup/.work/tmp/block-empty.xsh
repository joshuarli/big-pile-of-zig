proc bound(x: Int) -> Result[Unit] { match x { 0 => Ok(), else => {} } }
assert bound(1) is Ok(_)
