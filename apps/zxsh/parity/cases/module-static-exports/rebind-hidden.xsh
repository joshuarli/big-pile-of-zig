use types as fixture
type A = module {export pure identity(value: Int) -> Int}
type B = module {export pure missing() -> Int}
let a: A = fixture
let b: B = a
