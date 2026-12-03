proc read() [fs,error] -> Str { p"/zxsh-recovery-absent/child".read_text()? }
let failed: Result[Str] = try { read() }
match failed { Ok(_) => { print "unexpected" } Err(failure) => { print $failure.message } }
