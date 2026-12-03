error ReturnError = Failure : InvalidData
proc fail_leaf() [error] -> Result[Int] { Err(ReturnError.Failure("propagated failure")) }
proc nested() [error] -> Result[Int] { { { fail_leaf() } } }
let result = nested()
match result { Err(error) => assert error.message == "propagated failure"; Ok(_) => assert false }
