error E = Busy(message: Str) | Fatal(message: Str)
var attempts = 0
var cleaned = 0
proc attempt() -> Result[Str, E] {
  attempts += 1
  if attempts < 3 { Err(E.Busy(message: "busy")) } else { "done" }
}
proc cleanup() -> Result[Unit, E] {
  cleaned += 1
  if attempts == 1 { Err(E.Fatal(message: "first-cleanup")) } else { Ok() }
}
proc work() [time] -> Result[Str, E] {
  retry [0ms, 0ms] on (E.Busy) {
    defer cleanup()?
    attempt()?
  }
}
let result = work()
print $attempts $cleaned
match result {
  Ok(value) => { print $value }
  Err(E.Busy {message}) => { print "busy:" $message }
  Err(E.Fatal {message}) => { print "fatal:" $message }
}
attempts = 0
cleaned = 0
let top = retry [0ms, 0ms] on (E.Busy) {
  defer cleanup()?
  attempt()?
}
print $attempts $cleaned
match top {
  Ok(value) => { print $value }
  Err(E.Busy {message}) => { print "busy:" $message }
  Err(E.Fatal {message}) => { print "fatal:" $message }
}
