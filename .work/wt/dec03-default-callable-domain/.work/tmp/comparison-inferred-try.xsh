let failure = try { test.eq(1, 2)? }
if let Err(.Failed {message: detail}) = failure { print $detail }
