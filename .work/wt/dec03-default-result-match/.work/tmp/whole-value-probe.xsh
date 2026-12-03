let r: Result[Unit] = Ok()
let v = match r { Ok(x) => 1, Err(e) => 0 }
print $v
