let r = Ok(1)
let v = match r { Err(_) => null, Ok(x) => x }
print ${v ?? 2}
