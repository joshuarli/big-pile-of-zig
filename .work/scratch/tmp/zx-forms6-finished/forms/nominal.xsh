error Trouble = Missing(reason: Str)
let xs = [Ok(1), Err(Trouble.Missing("broken"))]
print ${xs.len()}
