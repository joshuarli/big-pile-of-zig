proc number() [] -> Int { print "number"; 7 }
proc nothing() [] -> Unit { print "unit" }
proc rejected() [] -> Result[Int] { Err(error.failure("needle")) }
assert ! (number() in [])
assert nothing() not in []
let outcome: Result[Bool] = try { rejected()? in [] }
assert outcome is Err(_)
assert [[1]] not in []
