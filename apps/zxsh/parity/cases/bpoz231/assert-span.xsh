error T = Bad(code: Int)
proc tight() [error] -> Result[Int, T] { assert false; return 1 }
proc spaced() [error] -> Result[Int, T] { assert false ; return 1 }
proc messaged() [error] -> Result[Int, T] { assert false, "m"; return 1 }
proc tail() [error] -> Result[Unit, T] { assert false }
pure pure_assert() -> Int { assert true; 1 }
