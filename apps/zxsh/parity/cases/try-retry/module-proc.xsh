use cleanup
let captured = try { cleanup.exercise()? }
print ${captured is Err(_)}
cleanup.exercise()?
