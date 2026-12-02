type Config = {workers: Int, note: Str?}
proc config() [io] -> Config {
  print "created"
  {workers: 4, note: null}
}
const field = "workers"
let projected: Int = config()[field]
let fetched: Result[Int] = config().get(field: "workers")
let spread: Int = config().get(...{field: field})?
let present: Result[Str?] = config().get("note")
assert present? == null
assert config().get("absent") is Err(_)
let total = projected + fetched? + spread
print $total
error Trouble = Bad(code: Int)
pure failed() -> Result[Int, Trouble] { Err(Trouble.Bad(7)) }
let selected = {answer: failed()}.get("answer")?
assert selected is Err(_)
