let e: Result[Unit] = Err(error.failure("x"))
let a = e ?? { |problem| problem.message }
print $a
