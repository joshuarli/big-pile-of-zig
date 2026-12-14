error Trouble = Bad(code: Int)
proc value() [error] -> Result[Int, Trouble] { assert false; return 1 }
print "ok"
