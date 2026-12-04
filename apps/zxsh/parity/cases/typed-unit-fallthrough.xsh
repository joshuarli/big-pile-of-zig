pure nothing() -> Result[Unit, Str] {}
pure failure() -> Result[Unit, Str] { Err("dropped") }
proc work(stop: Bool) [error] -> Result[Unit, Str] {
  let _ = failure()
  if stop { let _ = failure()? }
  print "finished"
}
assert nothing() is Ok(_)
assert work(false) is Ok(_)
let result = work(true)
print ${result is Err("dropped")}
