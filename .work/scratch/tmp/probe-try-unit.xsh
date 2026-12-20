proc wrapped() [error] -> Result[Unit] { assert false }
let result: Result[Unit] = try { wrapped() }
print ${result is Err(_)}
