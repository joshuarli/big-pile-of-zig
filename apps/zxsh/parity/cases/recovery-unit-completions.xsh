proc check() [error] -> Unit { assert false }
proc wrapped() [error] -> Result[Unit] { assert false }
let direct: Result[Unit] = try { check() }
let result: Result[Unit] = try { wrapped() }
let tail: Result[Unit] = try { assert false }
print ${direct is Err(_)} ${result is Err(_)} ${tail is Err(_)}
