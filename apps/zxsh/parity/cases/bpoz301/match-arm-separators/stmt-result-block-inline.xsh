let value: Result[Int] = Ok(3)
match value { Ok(3) => { print "three" } Ok(_) => { print "other" } Err(_) => print "error" }
