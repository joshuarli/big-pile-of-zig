pure noop(value) { }
let first: Unit = noop(1)
pure g(x: Unit) -> Int { 1 }
print ${g(first)}
