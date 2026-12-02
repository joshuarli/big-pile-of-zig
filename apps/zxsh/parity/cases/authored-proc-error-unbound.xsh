proc only_error() { Err("declined") }
let failure: Result[Unit] = only_error()
assert failure is Err(_)
