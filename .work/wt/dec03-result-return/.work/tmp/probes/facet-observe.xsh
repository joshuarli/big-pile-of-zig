error E = A : InvalidData
let result: Result[Int] = Err(E.A())
match result { Err(is InvalidData) => print "yes"; Err(_) => print "no"; Ok(_) => print "ok" }
