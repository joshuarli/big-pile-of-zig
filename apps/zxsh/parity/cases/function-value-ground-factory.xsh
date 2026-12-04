pure increment(value: Int) -> Int { value + 1 }
proc factory() { return increment }
let operation = factory()?
let answer = operation(41)
assert answer == 42
print $answer
