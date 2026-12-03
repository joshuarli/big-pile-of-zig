proc make_result() [] -> Result[Unit] { error.fail("tail") }
let captured: Result[Unit] = try { make_result() }
print ${captured is Err(_)}
