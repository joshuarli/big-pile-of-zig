proc read() [error] -> Str { [1].to_str() }
let failed: Result[Str] = try { read() }
match failed { Ok(_) => { print "unexpected" } Err(failure) => { print $failure.message } }
