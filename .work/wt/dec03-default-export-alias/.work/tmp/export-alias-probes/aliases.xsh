##! Callable alias controls.
pure combine(left: Int = 1, right: Int = 2) -> Int { left + right }
proc emit(value: Int = 5) [io] -> Int { print $value; value }
let private = combine
## Combines two numbers.
export let shared = combine
## Uses standard output.
export let shown = emit
## Ordinary exported value.
export let ordinary = 8
