proc choose() [error] -> Result[Int] { fail "reason" }
let matched = choose() is Err(reason)
print $matched
