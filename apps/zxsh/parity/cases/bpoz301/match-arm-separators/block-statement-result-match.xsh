let r: Result[Int] = Ok(2)
match r { Ok(value) => { print $value } Err(_) => { print "bad" } }
