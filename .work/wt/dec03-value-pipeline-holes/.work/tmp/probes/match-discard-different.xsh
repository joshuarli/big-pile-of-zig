let r: Result[Int, Str] = Ok(1)
match r { Ok(n) => n, Err(e) => e }
print "ok"
