let r = Ok(1)
let v = match r { Ok(x) => x, Err(e) => x }
print $v
