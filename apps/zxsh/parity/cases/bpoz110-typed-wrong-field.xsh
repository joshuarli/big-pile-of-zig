error A = Failed(code: Int)
proc invalid() [error] -> Result[Int, A] { return Err(A.Failed("wrong")) }
