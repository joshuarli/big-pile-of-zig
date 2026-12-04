type Wrong = pure(value: Str) -> Int
pure identity(value) { value }
let invalid: Wrong = identity
