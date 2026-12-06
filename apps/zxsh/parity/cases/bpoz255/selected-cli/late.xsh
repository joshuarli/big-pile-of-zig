##! A dependency of one command.
use shared
## Value from a shared dependency.
export pure value() { shared.value() }
