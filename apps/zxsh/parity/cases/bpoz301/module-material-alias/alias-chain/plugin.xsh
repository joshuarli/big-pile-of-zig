##! Module fixture.
use first as origin
use second
let first = origin.value
let copy = first
## Value.
export let value: Int = copy
## Alternate lexical import.
export let other: Int = second.value
## Reads the first lexical capture.
export pure captured() -> Int { copy }
