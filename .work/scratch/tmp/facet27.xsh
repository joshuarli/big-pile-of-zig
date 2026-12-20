error FetchError = Busy(message: Str) : Transient | Fatal(message: Str)
var attempts = 0
proc attempt(fatal: Bool) [error] -> Result[Str] {
  attempts += 1
  if fatal { return Err(FetchError.Fatal(message: "stop")) }
  if attempts < 3 { return Err(FetchError.Busy(message: "again")) }
  "ok"
}
let text = retry [0ms, 0ms] on (is Transient) { attempt(false)? }?
assert text == "ok"
assert attempts == 3
let stopped = retry [0ms] on (Transient) { attempt(true)? }
assert attempts == 4
assert stopped is Err(_)
