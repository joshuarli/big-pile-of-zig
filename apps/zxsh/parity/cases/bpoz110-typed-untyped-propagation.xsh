error Trouble = Bad(code: Int)
proc base() [error] -> Result[Int] { fail "bad" }
proc forward() [error] -> Result[Int, Trouble] { return base()? }
