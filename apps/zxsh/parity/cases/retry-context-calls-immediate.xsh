proc inner() [error] -> Result[Int] { fail "broken" }
proc outer() [error] -> Result[Int] { inner()? }
let result = retry [] { ctx "phase" { outer()? } }?
print $result
