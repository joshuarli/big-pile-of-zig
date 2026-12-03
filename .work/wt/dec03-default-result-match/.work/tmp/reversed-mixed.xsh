let r = Ok(1)
let v = match r { Err(_) => "wrong", Ok(x) => x }
print $v
