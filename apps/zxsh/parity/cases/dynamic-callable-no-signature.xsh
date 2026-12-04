type IntegerIdentity = pure(value: Int) -> Int
pure identity(value: Int) -> Int { value }
let dynamic: Pure = identity
let checked: IntegerIdentity = dynamic
