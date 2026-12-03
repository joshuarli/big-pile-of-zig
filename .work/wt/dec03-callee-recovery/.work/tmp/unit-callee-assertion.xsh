proc check() [error] -> Unit { assert false }
let direct: Result[Unit] = try { check() }
assert direct is Err(_)
