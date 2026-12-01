use types as fixture
type A = module {export pure identity(value: Int) -> Int}
type B = exact module {export pure identity(value: Int) -> Int}
let a: A = fixture
let b: B = a
