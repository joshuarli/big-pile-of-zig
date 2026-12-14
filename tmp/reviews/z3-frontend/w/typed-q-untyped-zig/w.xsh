error Trouble = Bad(code: Int)
proc parsed() -> Result[Int] { 1 }
proc value() [error] -> Result[Int, Trouble] { let v = parsed()?; return v }
print "ok"
