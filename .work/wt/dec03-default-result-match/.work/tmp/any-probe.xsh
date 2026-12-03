let r: Any = 1
let v = match r { Ok(_) => 1, Err(_) => 0 }
print $v
