##! Callable aliases with defaults.
pure combine(left: Int = 1, right: Int = 2) -> Int { left + right }
proc emit(value: Int = 5) [io] -> Int { print $value; value }
let private = combine
## Combines two numbers with defaults.
export let shared = combine
## Prints and returns a number.
export let shown = emit
## Stores an ordinary value.
export let ordinary = 8
