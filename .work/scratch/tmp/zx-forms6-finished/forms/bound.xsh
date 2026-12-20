let bad: Result[Unit] = Err(error.failure("x"))
let xs = [Ok(1), bad]
