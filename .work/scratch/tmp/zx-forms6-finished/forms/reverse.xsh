let xs = [Err(error.failure("x")), Ok(1)]
for r in xs { match r { Ok(v) => print $v; Err(e) => print ${e.message} } }
