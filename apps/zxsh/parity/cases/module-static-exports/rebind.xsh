use settings
type A = module {export pure identity(value: Int) -> Int}
let a: A = settings
let b: A = a
print ${b.identity(4)}
