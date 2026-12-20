let bad = error.failure("x")
let xs = [Ok(1), Err(bad)]
print ${xs.len()}
