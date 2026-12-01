error A = Failed(code: Int)
error B = Failed(code: Int)
proc invalid() [error] -> Result[Int, A] { return Err(B.Failed(7)) }
