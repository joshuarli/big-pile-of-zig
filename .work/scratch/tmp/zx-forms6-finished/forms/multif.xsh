let xs = [Ok(1), Err(error.failure("x")), Err(error.failure("y"))]
for r in xs { match r { Ok(v) => print $v; Err(e) => print ${e.message} } }
