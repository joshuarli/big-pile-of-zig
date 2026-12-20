let bad: Result[Int] = Ok(1)
let xs = [bad, Err(error.failure("x"))]
print ${xs.len()}
