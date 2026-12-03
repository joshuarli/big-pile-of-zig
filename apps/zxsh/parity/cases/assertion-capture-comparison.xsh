pure expect_assertion(error: AssertionError) -> Str { error.message }
pure explicit_comparison() -> Result[Unit, AssertionError] { try { test.eq(1, 2)? } }
let compared = try { test.eq(1, 2)? }
match compared { Err(error) => print ${expect_assertion(error)}; Ok(_) => print "unexpected" }
match explicit_comparison() { Err(error) => print ${expect_assertion(error)}; Ok(_) => print "unexpected" }
let broad: Result[Unit, Error] = try { assert false, "broad assertion" }
test.error_kind(broad, "AssertionError.Failed")
match broad { Err(error) => print $error.message; Ok(_) => print "unexpected" }
