proc mark(message: Str) [io] -> Unit { print $message }
proc fail() -> Result[Int] { Err("failed") }
proc choose(value = if true { defer mark("cleanup"); return fail()? } else { 4 }) [io, error] -> Result[Int] { print "body"; Ok(value) }
let captured = try { choose()? }
print ${captured ?? 9}
