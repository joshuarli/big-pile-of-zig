let xs = [Err(error.failure("x")), Err(error.failure("y")), Ok(2)]
for r in xs { match r { Ok(v) => print $v; Err(e) => print ${e.message} } }
