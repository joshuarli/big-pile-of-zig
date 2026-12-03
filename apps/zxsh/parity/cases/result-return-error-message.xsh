error E = A : InvalidData, NotFound | B : Other
let default: Result[Int] = Err(E.A())
let custom: Result[Int] = Err(E.B("custom"))
match default { Err(e) => assert e.message == "E.A"; Ok(_) => assert false }
match custom { Err(e) => assert e.message == "custom"; Ok(_) => assert false }
