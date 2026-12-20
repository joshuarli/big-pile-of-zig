proc check() [error] -> Unit { assert false }
let direct: Result[Unit] = try { check() }
print ${direct is Err(_)}
