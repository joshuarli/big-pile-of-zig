let xs = [Ok(1), Err("x")]
for r in xs { match r { Ok(v) => print $v; Err(e) => print $e } }
