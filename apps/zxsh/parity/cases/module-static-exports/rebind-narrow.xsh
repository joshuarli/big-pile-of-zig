use types as fixture
type A = exact module {export pure identity(value: Int) -> Int}
type B = module {export pure identity(number: Int) -> Int}
let a: A = fixture
let b: B = a
print ${b.identity(number: 7)}
