error Again = again(message: Str)
pure attempt(n: Int) -> Result[Int, Again] { if n < 2 { return Err(Again.again(message: "later")) }; Ok(n) }
var n = 0
let result: Result[Int, Again] = retry [0ms] { n += 1; attempt(n)? }
print (result ?? 0)
