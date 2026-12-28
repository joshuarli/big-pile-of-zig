let e: Result[Int] = Err(error.failure("x"))
let a = e ?? { |problem| problem.message }
print $a
