proc mark(message: Str) [io] { print $message }
error DefaultError = invalid(message: Str)
proc failing() [io, error] -> Result[Int] {
  defer mark("cleanup")
  Err(DefaultError.invalid(message: "default failed"))
}
proc later() [io] -> Int { print "later"; 2 }
proc choose(value = failing()?, other = later()) [io, error] -> Result[Int] { Ok(value + other) }
let captured = try { choose()? }
print ${match captured { Ok(_) => false, Err(_) => true }}
print ${choose(8, 9)?}
