##! helper library
pure helper() -> Int { 1 }
## Gives one.
export pure one() -> Int { helper() }
