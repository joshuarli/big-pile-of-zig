# `is Ok("text")` compares the success payload with a string literal.
let yes: Result[Str, Str] = Ok("yes")
let failed: Result[Str, Str] = Err("x")
let number: Result[Int, Str] = Ok(3)
print "${yes is Ok("yes")} ${yes is Ok("no")} ${failed is Ok("yes")} ${number is Ok(3)}"
if env.get("ZXSH_CASE_UNSET_VARIABLE") is Ok("yes") { print "set" } else { print "unset" }
