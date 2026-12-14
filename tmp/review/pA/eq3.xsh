pure keep(value) { value }
error E = Bad
let expected: Result[Int, E] = Err(E.Bad())
print ${keep(Err(E.Bad())) == expected}
