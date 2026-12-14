let r: Result[Int] = Ok(1)
let q = r is Ok(_) | Err(_)
print $q
