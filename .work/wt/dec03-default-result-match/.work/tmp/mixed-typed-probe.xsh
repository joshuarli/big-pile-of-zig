let r = Ok(1)
let v: Int = match r { Ok(x) => x, Err(_) => "wrong" }
print $v
