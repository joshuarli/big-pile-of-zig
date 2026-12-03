let r = Ok(1)
let v = match r { Ok(x) => { let n = 2; x + n }, Err(_) => { 0 }, }
print $v
