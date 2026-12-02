proc relay(callback, value) {
  let payload = callback(value)?
  payload
}
proc echo(value: Str) [] -> Result[Str] { value }
proc decline(value: Str) [error] -> Result[Str] { fail value }
assert relay(echo, "demo")? == "demo"
let declined = relay(decline, "halt") ?? "handled"
print $declined
