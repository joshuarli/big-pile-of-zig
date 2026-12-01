proc source() [error] -> Result[Int] { fail "missing" }
proc pass(value) { let _ = value; source()? }
let _ = pass(3)?
