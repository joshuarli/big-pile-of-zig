##! State with an unresolved result.
## Return the input unchanged.
export pure keep(value) { value }
## The exported result.
export let value = keep([])
print $value.len()
