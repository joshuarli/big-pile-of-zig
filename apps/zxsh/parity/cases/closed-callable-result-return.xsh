type IntIdentity = pure(value: Int) -> Int
pure identity(value: Int) -> Int { value }
proc factory() -> Result[IntIdentity] { return identity }
let operation = factory()?
assert operation(42) == 42
print $operation(42)
