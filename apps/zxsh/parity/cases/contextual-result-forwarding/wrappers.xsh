##! Wrappers for contextual Result arguments.
proc private_wrap(value) { value }
## Return the argument as the proc's success value.
export proc wrap(value) { private_wrap(value) }
