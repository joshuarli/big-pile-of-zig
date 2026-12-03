let r = Ok(1)
let v: Result[Int, Str] = match r { Err(_) => Err("wrong"), Ok(x) => Ok(x) }
print ${v?}
