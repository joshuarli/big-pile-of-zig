proc make_result() [] -> Result[Unit] { error.fail("tail") }
let captured = try { make_result() }
print ${captured is Err(_)}
let nested: Result[Result[Unit]] = try { make_result() }
print ${nested is Ok(_)}
