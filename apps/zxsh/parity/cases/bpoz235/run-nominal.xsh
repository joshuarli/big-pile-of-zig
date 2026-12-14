error Trouble = Bad(code: Int)
proc value() [process, error] -> Result[Int, Trouble] { run "true"; return 1 }
assert value()? == 1
