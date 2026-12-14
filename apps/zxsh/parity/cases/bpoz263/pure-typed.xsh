type Doubler = pure(value: Int) -> Int
pure twice(value: Int) -> Int { value * 2 }
let typed: Doubler = twice
let value = typed.call(2)?
print $value
