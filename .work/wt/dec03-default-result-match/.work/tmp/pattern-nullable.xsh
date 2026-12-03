let r: Result[Int]? = Ok(1)
let v = match r { Err(_) => 0, Ok(x) => x }
print $v
